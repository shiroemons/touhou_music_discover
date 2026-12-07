# frozen_string_literal: true

module Admin
  # 東方フラグが、付いている原曲から決まる値と違う楽曲とアルバムの数。
  # Admin::Actions::ChangeTouhouFlag を実行すると直る件数なので、判定はそちらの規則に合わせる。
  class TouhouFlagAudit
    def count
      @count ||= Track.connection.select_value(sql)
    end

    private

    def sql
      original, other = Track::ORIGINAL_OR_OTHER_TITLES

      Track.sanitize_sql_array([<<~SQL.squish, { original:, other: }])
        WITH judged_tracks AS (
          SELECT tracks.jan_code, tracks.is_touhou,
                 BOOL_AND(original_songs.title <> :original) AND NOT BOOL_AND(original_songs.title = :other) AS expected
          FROM tracks
          LEFT JOIN tracks_original_songs ON tracks_original_songs.track_id = tracks.id
          LEFT JOIN original_songs ON original_songs.code = tracks_original_songs.original_song_code
          GROUP BY tracks.id
        ), judged_albums AS (
          SELECT jan_code, BOOL_OR(expected) AS expected
          FROM judged_tracks
          GROUP BY jan_code
          HAVING BOOL_AND(expected IS NOT NULL)
        )
        SELECT (SELECT COUNT(*) FROM judged_tracks WHERE expected <> is_touhou) +
               (SELECT COUNT(*) FROM judged_albums JOIN albums USING (jan_code) WHERE expected <> albums.is_touhou)
      SQL
    end
  end
end
