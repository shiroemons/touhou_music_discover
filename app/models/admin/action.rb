# frozen_string_literal: true

module Admin
  class Action
    include ActiveModel::Model

    Field = Data.define(:name, :type, :required, :help)

    FIELD_DEFINITIONS = {
      'FetchAppleMusicAlbumById' => [
        Field.new(:album_id, :text, true, 'Apple MusicのアルバムIDを入力してください')
      ],
      'ReviewStreamingAlbum' => [
        Field.new(:status, :edition_status, true, nil),
        Field.new(:reason, :text, true, nil),
        Field.new(:expected, :hidden, true, nil)
      ],
      'ReplaceLineMusicAlbum' => [
        Field.new(:new_line_music_id, :text, true, nil),
        Field.new(:new_url, :text, false, nil),
        Field.new(:expected_old_line_music_id, :hidden, false, nil)
      ],
      'ImportTracksWithOriginalSongs' => [
        Field.new(:tsv_file, :file, true, nil)
      ]
    }.freeze

    MEMBER_ACTIONS = %w[
      ReviewStreamingAlbum
      UpdateYtmusicAlbumPayload
      FetchYtmusicAlbumDistributionDate
      ReplaceLineMusicAlbum
      DetectLineMusicAlbumReplacement
    ].freeze

    SPOTIFY_CATALOG_ACTIONS = %w[
      BulkRetrieval FetchSpotifyAlbum FetchMissingSpotifyAlbumByAppleMusicJan FetchMissingSpotifyTracks
      FetchSpotifyAudioFeatures FetchMissingSpotifyAudioFeatures UpdateSpotifyAlbum UpdateSpotifyTrack
    ].freeze

    attr_accessor :resource, :action_class_name

    def key
      action_class_name.underscore
    end

    def action_class
      require_dependency 'admin/actions'

      Admin::Actions.const_get(action_class_name, false)
    end

    # 一覧や詳細のように、どのサービスの画面かがわかっている場所で使う名前。
    def name
      I18n.t("admin.actions.#{key}.name", default: default_label)
    end

    # 実行中の表示のように、画面の外でも何の処理かがわかる名前。
    def label
      resource.streaming_service ? I18n.t('admin.actions.service_label', service: resource.streaming_service.label, name:) : name
    end

    def hint
      I18n.t("admin.actions.#{key}.hint", default: description)
    end

    def description
      I18n.t("admin.actions.#{key}.description", default: I18n.t('admin.actions.default_description'))
    end

    def fields
      FIELD_DEFINITIONS.fetch(action_class_name, [])
    end

    def field_preview?
      action_class.respond_to?(:field_preview?) && action_class.field_preview?
    end

    def member?
      MEMBER_ACTIONS.include?(action_class_name)
    end

    def collection?
      !member?
    end

    def preview(fields: {}, record: nil)
      return unless action_class.respond_to?(:preview)

      preview_method = action_class.method(:preview)
      parameter_names = preview_method.parameters.map(&:last)
      if preview_method.parameters.any? { |type, _name| type == :keyrest } ||
         (parameter_names.include?(:fields) && parameter_names.include?(:record))
        action_class.preview(fields:, record:)
      elsif parameter_names.include?(:fields)
        action_class.preview(fields:)
      elsif parameter_names.include?(:record)
        action_class.preview(record:)
      else
        action_class.preview
      end
    end

    def preview_partial
      action_class.preview_partial if action_class.respond_to?(:preview_partial)
    end

    def spotify_catalog?
      SPOTIFY_CATALOG_ACTIONS.include?(action_class_name)
    end

    def bulk_retrieval?
      action_class_name == 'BulkRetrieval'
    end

    def runnable?(preview_data = nil)
      return false if spotify_block_reason

      return action_class.runnable?(preview_data) if action_class.respond_to?(:runnable?)

      true
    end

    def dangerous?
      return action_class.dangerous? if action_class.respond_to?(:dangerous?)

      false
    end

    def uses_external_api?
      return action_class.uses_external_api? if action_class.respond_to?(:uses_external_api?)

      true
    end

    def run_label(preview_data = nil)
      return action_class.run_label(preview_data) if action_class.respond_to?(:run_label)

      I18n.t('admin.actions.run')
    end

    # 対象の件数など、説明文のほかに実行の前に確かめてほしいこと。なければ nil。
    def confirmation(preview_data = nil)
      action_class.confirmation(preview_data) if action_class.respond_to?(:confirmation)
    end

    def not_runnable_message
      reason = spotify_block_reason
      return reason if reason

      I18n.t(
        "admin.actions.#{key}.no_targets",
        default: I18n.t(
          "admin.actions.#{key}.no_candidates",
          default: I18n.t('admin.actions.no_targets')
        )
      )
    end

    def run(fields: {}, record: nil, action_run_id: nil)
      reason = spotify_block_reason
      return Admin::ActionResult.new(status: :error, message: reason) if reason

      action = action_class.new
      attach_progress_recorder(action)
      payload = { fields: fields_for_action(fields, record), action_run_id: }
      payload[:models] = [record] if record.present?

      if action.class.instance_method(:handle).parameters.any? { |type, _name| type == :keyrest }
        action.handle(**payload)
      else
        action.handle(payload)
      end

      Admin::ActionResult.from_response(action.response)
    rescue *SpotifyRetry::RATE_LIMIT_ERRORS => e
      SpotifyRateLimit.record_from_error!(e, source: action_class_name)
      Rails.logger.error("[Admin::Action] #{action_class_name} was rate limited: #{e.class} - #{e.message}")
      Admin::ActionResult.new(status: :error, message: e.message)
    rescue StandardError => e
      Rails.logger.error("[Admin::Action] #{action_class_name} failed: #{e.class} - #{e.message}")
      Admin::ActionResult.new(status: :error, message: e.message)
    end

    private

    def spotify_block_reason
      Spotify::CatalogQuota.new.blocked_message if spotify_catalog? && !bulk_retrieval?
    end

    def default_label
      return action_class.action_name if action_class.respond_to?(:action_name) && action_class.action_name.present?

      action_class.name.demodulize.underscore.humanize
    rescue StandardError
      action_class_name.underscore.humanize
    end

    def fields_for_action(fields, record)
      action_fields = fields.with_indifferent_access
      action_fields[:admin_resource_ids] = [record.id] if record.present?
      action_fields
    end

    public

    def field_label(field)
      I18n.t(
        "admin.actions.#{key}.fields.#{field.name}.label",
        default: field.name.to_s.humanize
      )
    end

    def field_help(field)
      I18n.t(
        "admin.actions.#{key}.fields.#{field.name}.help",
        default: field.help.to_s
      ).presence
    end

    private

    def attach_progress_recorder(action)
      progress_recorder = Admin::ActionProgress.current
      return if progress_recorder.blank?

      action.progress_recorder = progress_recorder if action.respond_to?(:progress_recorder=)

      %i[inform succeed warn error].each do |method_name|
        next unless action.respond_to?(method_name)

        original_method = action.method(method_name)
        action.define_singleton_method(method_name) do |message = nil, *args, **kwargs, &block|
          progress_recorder.record_message(message)
          original_method.call(message, *args, **kwargs, &block)
        end
      end
    end
  end
end
