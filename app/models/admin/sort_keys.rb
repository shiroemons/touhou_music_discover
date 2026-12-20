# frozen_string_literal: true

module Admin
  # 一覧のテーブルにない値で並べ替えるための相関サブクエリ。
  # JOIN で並べ替えると、関連が複数あるレコードが増えたり、関連がないレコードが消えたりする。
  module SortKeys
    class << self
      def album_circle_name
        subquery(circle_links(Album.arel_table[:id]), Circle.arel_table[:name].minimum)
      end

      def album_tracks_count
        subquery(album_tracks, Arel.star.count)
      end

      def album_missing_original_songs_count
        subquery(album_tracks.missing_original_songs, Arel.star.count)
      end

      def album_distributed_on
        ytmusic_albums = YtmusicAlbum.arel_table
        subquery(YtmusicAlbum.unscoped.selected.where(ytmusic_albums[:album_id].eq(Album.arel_table[:id])), ytmusic_albums[:distributed_on].minimum)
      end

      def track_distributed_on
        albums = Album.arel_table
        ytmusic_albums = YtmusicAlbum.arel_table
        album_ids = Album.unscoped.where(albums[:jan_code].eq(Track.arel_table[:jan_code])).select(:id)

        subquery(YtmusicAlbum.unscoped.selected.where(album_id: album_ids), ytmusic_albums[:distributed_on].minimum)
      end

      def circle_albums_count
        subquery(CirclesAlbum.where(CirclesAlbum.arel_table[:circle_id].eq(Circle.arel_table[:id])), Arel.star.count)
      end

      def circle_latest_distributed_on
        ytmusic_albums = YtmusicAlbum.arel_table
        links = CirclesAlbum.arel_table
        album_ids = CirclesAlbum.where(links[:circle_id].eq(Circle.arel_table[:id])).select(:album_id)

        subquery(YtmusicAlbum.unscoped.selected.where(album_id: album_ids), ytmusic_albums[:distributed_on].maximum)
      end

      def original_songs_count
        subquery(OriginalSong.unscoped.where(OriginalSong.arel_table[:original_code].eq(Original.arel_table[:code])), Arel.star.count)
      end

      def original_song_arrangements_count
        links = TracksOriginalSong.arel_table
        subquery(TracksOriginalSong.where(links[:original_song_code].eq(OriginalSong.arel_table[:code])), Arel.star.count)
      end

      def streaming_jan_code(model_class)
        albums = Album.arel_table
        subquery(Album.unscoped.where(albums[:id].eq(model_class.arel_table[:album_id])), albums[:jan_code])
      end

      def streaming_circle_name(model_class)
        subquery(circle_links(model_class.arel_table[:album_id]), Circle.arel_table[:name].minimum)
      end

      # 音響特徴は曲番を持たないため、元になった Spotify の曲の並びを借りる。
      def audio_feature_position
        tracks = Track.arel_table
        spotify_tracks = SpotifyTrack.arel_table
        features = SpotifyTrackAudioFeature.arel_table
        track = Track.where(tracks[:id].eq(features[:track_id]))
        spotify_track = SpotifyTrack.unscoped.where(spotify_tracks[:id].eq(features[:spotify_track_id]))

        [
          subquery(track, tracks[:jan_code]).desc.nulls_last,
          subquery(spotify_track, spotify_tracks[:disc_number]).asc.nulls_last,
          subquery(spotify_track, spotify_tracks[:track_number]).asc.nulls_last
        ]
      end

      private

      def subquery(relation, value)
        Arel::Nodes::Grouping.new(relation.select(value).arel)
      end

      def album_tracks
        Track.where(Track.arel_table[:jan_code].eq(Album.arel_table[:jan_code]))
      end

      def circle_links(album_id)
        CirclesAlbum.joins(:circle).where(CirclesAlbum.arel_table[:album_id].eq(album_id))
      end
    end
  end
end
