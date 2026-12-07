# frozen_string_literal: true

module Admin
  module Resources
    module DeletionHelper
      # 一緒に消えるもののうち、付け直すのに手間がかかるものを伝える。
      def admin_deletion_impact(record)
        counts = admin_deletion_counts(record)
        return if counts.values.sum.zero?

        t("admin.confirm.deletion_impact.#{record.model_name.i18n_key}", **counts.transform_values { number_with_delimiter(it) })
      end

      private

      def admin_deletion_counts(record)
        case record
        when Album then { tracks: record.tracks.count }
        when Circle then { albums: record.circles_albums.count }
        when Original then { songs: record.original_songs.count, assignments: record.song_assignments.count }
        when OriginalSong then { assignments: record.tracks_original_songs.count }
        else {}
        end
      end
    end
  end
end
