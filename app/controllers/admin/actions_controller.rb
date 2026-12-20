# frozen_string_literal: true

require 'fileutils'

module Admin
  class ActionsController < BaseController
    before_action :authenticate_admin_if_configured
    before_action :set_resource_config
    before_action :set_record
    before_action :set_action
    helper_method :action_entry_path, :action_run_progress_path

    def show
      load_action_run
    end

    def new
      @action_field_values = default_action_fields
      @action_preview = @action.field_preview? ? nil : @action.preview(record: @record)
    end

    def preview
      @action_field_values = action_fields
      @action_preview = @action.preview(fields: @action_field_values, record: @record)
      @action_field_values['expected'] = @action_preview.fingerprint if @action_preview.is_a?(StreamingAlbumReview)
      render :new
    end

    def create
      fields = action_fields
      action_preview = @action.preview(fields:, record: @record)
      if action_preview.is_a?(StreamingAlbumReview) && fields['expected'] != action_preview.fingerprint
        action_preview = nil
        fields.delete('expected')
      end
      unless @action.runnable?(action_preview)
        unless @action.field_preview?
          redirect_to action_entry_path, alert: @action.not_runnable_message
          return
        end

        @action_field_values = fields
        @action_preview = action_preview
        flash.now[:alert] = @action.not_runnable_message
        render :new, status: :unprocessable_content
        return
      end

      run_id = SecureRandom.uuid
      fields = prepare_action_fields(run_id, fields)
      job = build_action_job(run_id:, fields:)
      Admin::ActionRun.create!(
        run_id:,
        resource_key: @resource_config.key,
        action_key: @action.key,
        action_label: @action.label,
        redirect_path:,
        job_id: job.job_id,
        run_path: action_run_path(run_id)
      )
      enqueue_action_job(job, run_id:)

      redirect_to action_run_path(run_id)
    end

    def progress
      load_action_run
      response.set_header(
        'X-Admin-Action-Polling',
        Admin::ActionRun.active_status?(@action_run.fetch('status', nil)).to_s
      )

      respond_to do |format|
        format.turbo_stream
      end
    end

    private

    def set_resource_config
      @resource_config = Admin::Resource.find!(params[:resource])
    end

    def set_action
      @action = @resource_config.action_for!(params[:action_key])
      raise ActiveRecord::RecordNotFound, "Action is not available for collection: #{@action.key}" if @record_id.blank? && @action.member?
    end

    def set_record
      @record_id = params[:id]
      @record = @resource_config.model_class.find(@record_id) if @record_id.present?
    end

    def action_fields
      return {} if params[:fields].blank?

      params.expect(fields: [*@action.fields.map(&:name)]).to_h
    end

    def default_action_fields
      return {} if @record.blank?
      return {} unless @action.action_class_name == 'ReplaceLineMusicAlbum' && @resource_config.model_class == LineMusicAlbum

      requested_replacement_id = params[:new_line_music_id].presence
      replacement_candidate = if @record.respond_to?(:pending_replacement_candidate)
                                if requested_replacement_id.present?
                                  @record.pending_replacement_candidate(line_music_id: requested_replacement_id)
                                else
                                  @record.pending_replacement_candidate
                                end
                              end

      {
        'expected_old_line_music_id' => @record.line_music_id,
        'new_line_music_id' => requested_replacement_id || replacement_candidate&.line_music_id,
        'new_url' => replacement_candidate&.url
      }.compact
    end

    def prepare_action_fields(run_id, fields)
      fields.transform_values.with_index do |value, index|
        value.respond_to?(:tempfile) ? persist_uploaded_file(run_id, index, value) : value
      end
    end

    def persist_uploaded_file(run_id, index, uploaded_file)
      upload_dir = Rails.root.join('tmp/admin_action_uploads', run_id)
      FileUtils.mkdir_p(upload_dir)
      extension = File.extname(uploaded_file.original_filename.to_s)
      path = upload_dir.join("#{index}#{extension}")
      FileUtils.cp(uploaded_file.tempfile.path, path)
      Admin::ActionUploadedFile.new(
        path: path.to_s,
        content_type: uploaded_file.content_type,
        original_filename: uploaded_file.original_filename
      ).as_job_argument
    end

    def build_action_job(run_id:, fields:)
      Admin::ActionJob.new(
        run_id:,
        resource_key: @resource_config.key,
        action_key: @action.key,
        fields:,
        record_id: @record_id
      )
    end

    def enqueue_action_job(job, run_id:)
      job.enqueue
    rescue SolidQueue::Job::EnqueueError => e
      Rails.logger.error("[Admin::ActionsController] #{@action.key} enqueue failed: #{e.class} - #{e.message}")
      Admin::ActionRun.fail!(run_id, e)
      cleanup_uploaded_files(run_id)
    end

    def cleanup_uploaded_files(run_id)
      FileUtils.rm_rf(Rails.root.join('tmp/admin_action_uploads', run_id))
    end

    def load_action_run
      monitor = Admin::ActionRunMonitor.new
      @action_run = monitor.refresh(Admin::ActionRun.find!(params[:run_id]))
      return unless @action_run['action_key'] == 'bulk_retrieval'

      heartbeat = monitor.heartbeat_for(@action_run['job_id']) if @action_run['status'] == 'processing'
      @bulk_report = BulkRetrievalReport.new(@action_run, heartbeat:)
    rescue Admin::ActionRun::NotFound
      raise ActiveRecord::RecordNotFound, "Unknown admin action run: #{params[:run_id]}"
    end

    def redirect_path
      return admin_resource_path(@resource_config.key, @record) if @record.present?

      admin_resources_path(@resource_config.key)
    end

    def action_run_path(run_id)
      return admin_member_resource_action_run_path(@resource_config.key, @record, @action.key, run_id) if @record.present?

      admin_resource_action_run_path(@resource_config.key, @action.key, run_id)
    end

    def action_run_progress_path(run_id)
      return admin_member_resource_action_run_progress_path(@resource_config.key, @record, @action.key, run_id) if @record.present?

      admin_resource_action_run_progress_path(@resource_config.key, @action.key, run_id)
    end

    def action_entry_path
      return admin_member_resource_action_path(@resource_config.key, @record, @action.key) if @record.present?

      admin_resource_action_path(@resource_config.key, @action.key)
    end
  end
end
