# frozen_string_literal: true

module AppleMusicClient
  class Track
    LIMIT = 100

    def self.fetch_album_tracks(apple_music_album)
      return if apple_music_album.album_id.blank? || apple_music_album.rejected?

      known_ids = Array(apple_music_album.payload&.dig('relationships', 'tracks', 'data')).pluck('id')
      saved = apple_music_album.apple_music_tracks.includes(:track).to_a
      complete = StreamingTrackImport.complete?(apple_music_album, saved, :apple_music_id, known_ids) do |row|
        row.apple_music_album_id == apple_music_album.id && row.duration_ms.to_i.positive? && row.artist_name.present? &&
          row.payload['id'] == row.apple_music_id && AppleMusicTrack.matching_parent?(row.payload, apple_music_album) &&
          row.payload.dig('attributes', 'isrc') == row.isrc
      end
      return if complete

      am_tracks = fetch_tracks(apple_music_album.apple_music_id)
      am_tracks.each do |am_track|
        AppleMusicTrack.save_track(apple_music_album, am_track)
      end
    end

    def self.fetch_tracks(album_id)
      am_tracks = []
      offset = 0
      loop do
        tracks = AppleMusic::Album.get_relationship(album_id, :tracks, limit: LIMIT, offset:)
        am_tracks.push(*tracks)
        break if tracks.size < LIMIT

        offset += LIMIT
      end
      am_tracks
    end

    def self.fetch_tracks_by_isrc(isrc)
      am_tracks = AppleMusic::Song.get_collection_by_isrc(isrc)
      am_tracks.each do |am_track|
        next if am_track.isrc != isrc
        next unless am_track.albums&.dig('data')

        am_track.albums['data'].each do |am_album|
          apple_music_album = AppleMusicClient::Album.fetch(am_album['id'])
          AppleMusicClient::Track.fetch_album_tracks(apple_music_album) if apple_music_album
        end
      end
    end

    def self.update_tracks(apple_music_tracks)
      ids = apple_music_tracks.map(&:apple_music_id)
      am_tracks = AppleMusic::Song.get_collection_by_ids(ids)
      am_tracks.each do |am_track|
        apple_music_track = apple_music_tracks.find { it.apple_music_id == am_track.id }
        AppleMusicTrack.save_track(apple_music_track.apple_music_album, am_track) if apple_music_track
      end
    end
  end
end
