# frozen_string_literal: true

module Admin
  module Resources
    module DeletionHelper
      # 一緒に消えるもののうち、付け直すのに手間がかかるものを伝える。
      def admin_deletion_impact(record)
        key, counts = admin_deletion_counts(record)
        return if key.nil? || counts.values.sum.zero?

        t("admin.confirm.deletion_impact.#{key}", **counts.transform_values { number_with_delimiter(it) })
      end

      private

      def admin_deletion_counts(record)
        case record
        when Album then [:album, { tracks: record.tracks.count }]
        when Track then [:track, { deliveries: admin_track_deliveries_count(record), assignments: record.tracks_original_songs.count }]
        when Circle then [:circle, { albums: record.circles_albums.count }]
        when Original then [:original, { songs: record.original_songs.count, assignments: record.song_assignments.count }]
        when OriginalSong then [:original_song, { assignments: record.tracks_original_songs.count }]
        when *StreamingService.all.map(&:album_class)
          [:streaming_album, { tracks: record.public_send(StreamingService.for_model(record.class).track_association).count }]
        end
      end

      def admin_track_deliveries_count(track)
        StreamingService.all.sum { track.public_send(it.track_association).count }
      end
    end
  end
end
