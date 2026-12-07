# frozen_string_literal: true

module Admin
  module Resources
    module DeletionHelper
      # 一緒に消えるもののうち、付け直すのに手間がかかるものを伝える。
      def admin_deletion_impact(record)
        case record
        when Circle then admin_detached_text(:circle, record.circles_albums.count)
        when OriginalSong then admin_detached_text(:original_song, record.tracks_original_songs.count)
        else admin_deleted_text(admin_deleted_counts(record))
        end
      end

      private

      def admin_detached_text(key, number)
        t("admin.confirm.deletion_impact.#{key}", number: number_with_delimiter(number)) if number.positive?
      end

      def admin_deleted_text(counts)
        items = counts.select { |_, number| number.positive? }.map do |name, number|
          t("admin.confirm.deletion_impact.items.#{name}", number: number_with_delimiter(number))
        end
        t('admin.confirm.deletion_impact.deleted', items: items.join(t('admin.confirm.deletion_impact.separator'))) if items.any?
      end

      def admin_deleted_counts(record)
        case record
        when Album then { tracks: record.tracks.count }
        when Track then { deliveries: admin_track_deliveries_count(record), original_songs: record.tracks_original_songs.count }
        when Original then { songs: record.original_songs.count, assignments: record.song_assignments.count }
        when *StreamingService.all.map(&:album_class)
          { streaming_tracks: record.public_send(StreamingService.for_model(record.class).track_association).count }
        else {}
        end
      end

      def admin_track_deliveries_count(track)
        StreamingService.all.sum { track.public_send(it.track_association).count }
      end
    end
  end
end
