# frozen_string_literal: true

module SpotifyClient
  class Track
    # SpotifyApi (lib/spotify_api) 経由でトラックを取得する新経路。
    class NativeBackend
      def self.update_tracks(spotify_tracks)
        s_tracks = SpotifyApi::Track.find_many(spotify_tracks.map(&:spotify_id))
        tracks_by_spotify_id = spotify_tracks.index_by(&:spotify_id)
        s_tracks.each do |s_track|
          spotify_track = tracks_by_spotify_id[s_track.id]
          SpotifyTrack.save_track(spotify_track.spotify_album, s_track) if spotify_track
        end
      rescue *SpotifyRetry::RATE_LIMIT_ERRORS => e
        SpotifyRateLimit.record_from_error!(e, source: 'SpotifyClient::Track.update_tracks')
        raise
      end
    end
  end
end
