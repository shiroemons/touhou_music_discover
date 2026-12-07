# frozen_string_literal: true

module Admin
  module Resources
    module LineMusicAvailabilityHelper
      private

      def admin_line_music_catalog_availability_value(record)
        return tag.span(t('admin.shared.blank'), class: 'admin-muted-text') unless record.is_a?(LineMusicAlbum)

        tag.div(class: 'admin-catalog-availability') do
          safe_join(
            [
              tag.span(
                t(
                  'admin.line_music_availability.counts',
                  line_count: record.total_tracks.to_i,
                  catalog_count: record.catalog_track_count
                ),
                class: 'admin-catalog-availability-counts'
              ),
              admin_line_music_availability_badge(record)
            ]
          )
        end
      end

      def admin_line_music_availability_badge(record)
        label, badge_class = case record.catalog_availability_status
                             when :shortage
                               [
                                 t('admin.line_music_availability.shortage', count: record.unavailable_track_count),
                                 'adm-badge--warn'
                               ]
                             when :excess
                               [t('admin.line_music_availability.excess'), 'adm-badge--warn']
                             when :complete
                               [t('admin.line_music_availability.complete'), 'adm-badge--ok']
                             else
                               [t('admin.line_music_availability.unknown'), '']
                             end

        tag.span(label, class: ['adm-badge', badge_class])
      end
    end
  end
end
