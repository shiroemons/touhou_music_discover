# frozen_string_literal: true

module AppleMusicClient
  class Album
    LIMIT = 100

    def self.fetch(album_id)
      return if album_id.blank?

      existing = AppleMusicAlbum.find_by(apple_music_id: album_id)
      return if existing&.rejected?
      return existing if existing

      am_album = AppleMusic::Album.find(album_id)
      AppleMusicAlbum.save_album(am_album, expected_id: album_id)
    end

    def self.fetch_artists_albums(am_artist_id)
      am_albums = fetch_albums(am_artist_id)
      return unless am_albums.respond_to?(:each)

      am_albums.each do |am_album|
        AppleMusicAlbum.save_album(am_album)
      end
    end

    def self.fetch_albums(artist_id)
      am_albums = []
      offset = 0
      loop do
        albums = AppleMusic::Artist.get_relationship(artist_id, :albums, limit: LIMIT, offset:)
        am_albums.push(*albums)
        break if albums.size < LIMIT

        offset += LIMIT
      end
      am_albums
    rescue AppleMusic::ApiError => e
      puts artist_id
      Rails.logger.warn e
    end

    def self.update_albums(apple_music_albums)
      ids = apple_music_albums.map(&:apple_music_id)
      am_albums = AppleMusic::Album.list(ids:)
      am_albums.each do |am_album|
        apple_music_album = apple_music_albums.find { it.apple_music_id == am_album.id }
        AppleMusicAlbum.save_album(am_album) if apple_music_album
      end
    end
  end
end
