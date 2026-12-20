# frozen_string_literal: true

module Admin
  class ResourcesController < BaseController
    before_action :authenticate_admin_if_configured
    before_action :set_resource_config
    before_action :set_record, only: %i[show edit update destroy]

    def index
      @list = @resource_config.list
      @filters = @resource_config.filters
      @active_filters = @resource_config.normalize_filters(params.fetch(:filters, {}), filters: @filters)
      scope = @resource_config.search(@list.scope, params.fetch(:q, nil).to_s.strip)
      scope = @resource_config.filter(scope, @active_filters, filters: @filters)
      @view = list_view
      scope = if @view == :releases
                @releases = AlbumReleases.new(scope, selected: params[:released_on])
                @releases.scope
              else
                @list.sort(scope, params[:sort], params[:direction])
              end
      @pagy, records = pagy(:offset, scope, limit: Admin::Resource::DEFAULT_ITEMS)
      @rows = @list.rows(records, view: @view)
    end

    def show; end

    def new
      @record = @resource_config.model_class.new
    end

    def edit; end

    def create
      @record = @resource_config.model_class.new
      return render :new, status: :unprocessable_content unless assign_resource_params

      if save_record
        redirect_to admin_resource_path(@resource_config.key, @record), notice: "#{@resource_config.label}を作成しました。"
      else
        render :new, status: :unprocessable_content
      end
    end

    def update
      return render :edit, status: :unprocessable_content unless assign_resource_params

      if save_record
        redirect_to admin_resource_path(@resource_config.key, @record), notice: "#{@resource_config.label}を更新しました。"
      else
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      multiple = @record.is_a?(Album) && [@record.apple_music_albums, @record.ytmusic_albums, @record.spotify_albums].any?(&:many?)
      return redirect_to admin_resource_path(@resource_config.key, @record), alert: t('admin.record.deletion_refused.multiple_editions') if multiple

      @record.destroy!
      redirect_to admin_resources_path(@resource_config.key), notice: "#{@resource_config.label}を削除しました。"
    rescue ActiveRecord::InvalidForeignKey, ActiveRecord::DeleteRestrictionError => e
      logger.warn("#{@resource_config.key} #{@record.id}: #{e.message}")
      redirect_to admin_resource_path(@resource_config.key, @record), alert: t("admin.record.deletion_refused.#{e.class.name.demodulize.underscore}")
    end

    private

    def set_resource_config
      @resource_config = Admin::Resource.find!(params[:resource])
    end

    def set_record
      @record = @resource_config.model_class.find(params.expect(:id))
    end

    # サイドバーやホームの件数など、見せ方を指定しないリンクからも、前に選んだ見せ方で開く。
    def list_view
      return @list.views.first if @list.views.one?

      chosen = @list.view(params[:view])
      remember_view(chosen) if chosen && !background_request?
      chosen || @list.view(cookies[view_cookie_key]) || @list.views.first
    end

    def remember_view(view)
      cookies.permanent[view_cookie_key] = { value: view.to_s, path: admin_root_path, httponly: true, same_site: :lax }
    end

    def view_cookie_key = "admin_#{@resource_config.key}_view"

    # 続きの読み込みや、リンクに触れただけの Turbo の先読みは、見せ方を選んだことにならない。
    def background_request?
      request.xhr? || request.headers['X-Sec-Purpose'] == 'prefetch'
    end

    # 必須と重複の決まりは、DB の制約だけにあるものが多い。反した項目を、ほかの入力エラーと同じように見せる。
    def save_record
      @record.save
    rescue ActiveRecord::NotNullViolation => e
      @record.errors.add(e.cause.result.error_field(PG::PG_DIAG_COLUMN_NAME), :blank)
      false
    rescue ActiveRecord::RecordNotUnique => e
      @record.errors.add(unique_attribute(e.cause.result.error_field(PG::PG_DIAG_CONSTRAINT_NAME)), :taken)
      false
    end

    # 複数の列の組み合わせなら、親を指す列の後に置かれた、その行自身の ID を選ぶ。
    def unique_attribute(index_name)
      model_class = @resource_config.model_class
      model_class.schema_cache.indexes(model_class.table_name).find { it.name == index_name }&.columns&.last || model_class.primary_key
    end

    def assign_resource_params
      @record.assign_attributes(permitted_resource_params)
      true
    rescue JSON::ParserError => e
      @record.errors.add(:base, "JSONの形式が正しくありません: #{e.message}")
      false
    end

    def permitted_resource_params
      attributes = params.expect(record: [*@resource_config.attributes_for_form]).to_h

      @resource_config.attributes_for_form.each do |attribute|
        next unless @resource_config.json_attribute?(attribute)
        next unless attributes.key?(attribute)

        raw = attributes[attribute]
        if raw.nil? || (raw.is_a?(String) && raw.blank?)
          attributes[attribute] = nil
          next
        end

        value = raw.is_a?(String) ? JSON.parse(raw) : raw
        raise JSON::ParserError, 'JSONオブジェクトが必要です' unless value.is_a?(Hash)

        attributes[attribute] = value
      end

      attributes.except!(*@resource_config.readonly_attributes_for_update) if @record.persisted?

      attributes
    end
  end
end
