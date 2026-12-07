# frozen_string_literal: true

module Admin
  module Resources
    # 詳細画面の部品。一覧で使う display_helper とは独立して、詳細だけの見た目を持つ。
    module RecordHelper
      SPECIAL_VALUE_ATTRIBUTES = %w[
        tracks_status streaming_tracks_status catalog_availability unavailable_catalog_tracks
        title_source_override display_title_source distribution_source
      ].freeze
      # 配信4行・曲の表・サークルの欄にすでに出ている関連。
      ALBUM_SECTIONS_SHOWN_ABOVE = Admin::StreamingService.all.flat_map { |service| [service.album_association, service.track_association] }
                                                          .push(:circles, :tracks).map(&:to_sym).freeze

      # 詳細の値。JSON は折りたたみに回すので、ここでは真偽値・日時・参照などを扱う。
      def admin_record_value(resource_config, record, attribute)
        return admin_display_value(resource_config, record, attribute) if attribute.to_s.in?(SPECIAL_VALUE_ATTRIBUTES)

        value = resource_config.value_for(record, attribute)
        case value
        when true then tag.span('true', class: 'adm-badge adm-badge--ok')
        when false then tag.span('false', class: 'adm-badge')
        else admin_display_value(resource_config, record, attribute)
        end
      end

      def admin_record_json_attribute?(resource_config, record, attribute)
        return false if attribute.to_s.in?(SPECIAL_VALUE_ATTRIBUTES)

        resource_config.value_for(record, attribute).is_a?(Hash) || resource_config.value_for(record, attribute).is_a?(Array)
      end

      def admin_record_title(record)
        return record.display_name.to_s if record.is_a?(Album) || record.is_a?(Track)

        admin_record_label(record)
      end

      def admin_record_external_link(url)
        return if url.blank?

        link_to(url, target: '_blank', rel: 'noopener noreferrer', class: 'adm-btn adm-btn--link adm-btn--sm') do
          safe_join([tag.span(t('admin.record.open_external')), admin_icon(:box_arrow_up_right)])
        end
      end

      def admin_service_record_detail_link(service, record, kind: :album)
        return if record.blank?

        resource_key = kind == :album ? service.albums_resource : service.tracks_resource
        link_to(t('admin.record.detail'), admin_resource_path(resource_key, record), class: 'adm-btn adm-btn--link adm-btn--sm')
      end
    end
  end
end
