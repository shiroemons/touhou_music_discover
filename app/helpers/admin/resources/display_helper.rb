# frozen_string_literal: true

module Admin
  module Resources
    # 詳細の「項目」に出す値。
    module DisplayHelper
      include TitleSourceDisplayHelper

      def admin_display_value(resource_config, record, attribute)
        return admin_tracks_status_value(record) if attribute.to_s == 'tracks_status'
        return admin_streaming_tracks_status_value(record) if attribute.to_s == 'streaming_tracks_status'
        return admin_line_music_catalog_availability_value(record) if attribute.to_s == 'catalog_availability'
        return admin_line_music_unavailable_tracks_value(record) if attribute.to_s == 'unavailable_catalog_tracks'

        value = resource_config.value_for(record, attribute)
        return t("admin.actions.review_streaming_album.#{value}") if attribute.to_s == 'selection_status'
        return admin_album_title_source_value(record, attribute, value) if record.is_a?(Album) && attribute.to_s.in?(%w[title_source_override display_title_source])
        return admin_ytmusic_distribution_source_value(value) if record.is_a?(YtmusicAlbum) && attribute.to_s == 'distribution_source'

        reference_record = admin_reference_record(record, attribute, value)
        return admin_reference_value(reference_record) if reference_record

        enum_label = resource_config.enum_options_for(attribute)&.rassoc(value)&.first
        return enum_label if enum_label

        case value
        when true, false
          t("admin.shared.boolean.#{value}")
        when Hash, Array
          tag.pre(admin_pretty_json(value), class: 'admin-json-block')
        when Time, DateTime
          value.in_time_zone('Asia/Tokyo').strftime('%Y-%m-%d %H:%M:%S')
        when Date
          value.iso8601
        else
          admin_scalar_value(record, attribute, value)
        end
      end

      private

      def admin_pretty_json(value)
        JSON.pretty_generate(value)
      rescue JSON::GeneratorError
        value.to_s
      end

      def admin_ytmusic_distribution_source_value(value)
        return tag.span(t('admin.shared.blank'), class: 'admin-muted-text') if value.blank?

        t("admin.values.ytmusic_album.distribution_source.#{value}", default: value.to_s)
      end

      def admin_scalar_value(record, attribute, value)
        return tag.span(t('admin.shared.blank'), class: 'admin-muted-text') if value.blank?
        return link_to(value, value, target: '_blank', rel: 'noopener') if attribute.to_s.end_with?('url') && value.to_s.start_with?('http')
        return admin_value_with_thumbnail(record, value) if attribute.to_s.in?(%w[name title display_name]) && admin_record_image_url(record).present?

        value.to_s
      end

      def admin_value_with_thumbnail(record, value)
        tag.span(class: 'admin-value-with-thumb') do
          safe_join([admin_record_thumbnail(record, label: value.to_s), tag.span(value.to_s)])
        end
      end
    end
  end
end
