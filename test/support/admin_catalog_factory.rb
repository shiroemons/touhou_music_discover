# frozen_string_literal: true

# 管理画面のテストで使う、アルバム・楽曲・配信データの組み立て。
module AdminCatalogFactory
  SERVICE_IDENTIFIERS = { spotify: :spotify_id, apple_music: :apple_music_id, line_music: :line_music_id }.freeze
  LABEL_ATTRIBUTES = { label: Album::TOUHOU_MUSIC_LABEL }.freeze

  def create_catalog_album(jan_code, tracks: 1, services: Admin::StreamingService.all.map(&:key), name: "Album #{jan_code}", circle: nil)
    album = Album.create!(jan_code:)
    album.circles << Circle.find_or_create_by!(name: circle) if circle
    catalog_tracks = Array.new(tracks) { |index| Track.create!(jan_code:, isrc: "#{jan_code}-#{index + 1}") }
    services.each { |service| create_service_album(service, album, catalog_tracks, name:) }
    album
  end

  def create_service_album(service, album, tracks, name:, **attributes)
    definition = Admin::StreamingService.find!(service)
    service_album = definition.album_class.create!(
      album:, name:, total_tracks: tracks.size, **service_album_attributes(service, album), **attributes
    )
    tracks.each_with_index do |track, index|
      definition.track_class.create!(
        album:, track:, definition.album_association => service_album, name: "#{name} #{index + 1}", track_number: index + 1,
        **service_track_attributes(service, track)
      )
    end
    service_album
  end

  def create_admin_original_song(code, title: "Original Song #{code}", original_code: "O-#{code}")
    original = Original.find_or_create_by!(code: original_code) do |record|
      record.assign_attributes(title: "Original #{original_code}", short_title: original_code, original_type: 'windows', series_order: 1)
    end
    OriginalSong.create!(code:, original:, title:, composer: 'ZUN', track_number: 1)
  end

  private

  def service_album_attributes(service, album)
    value = "#{service}-#{album.jan_code}"
    return { browse_id: value } if service == :ytmusic

    attributes = { SERVICE_IDENTIFIERS.fetch(service) => value }
    attributes.merge!(LABEL_ATTRIBUTES) unless service == :line_music
    attributes[:album_type] = 'album' if service == :spotify
    attributes
  end

  def service_track_attributes(service, track)
    value = "#{service}-#{track.isrc}"
    return { video_id: value, playlist_id: "playlist-#{value}" } if service == :ytmusic

    attributes = { SERVICE_IDENTIFIERS.fetch(service) => value, disc_number: 1 }
    service == :line_music ? attributes : attributes.merge(LABEL_ATTRIBUTES)
  end
end
