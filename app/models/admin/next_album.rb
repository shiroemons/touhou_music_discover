# frozen_string_literal: true

module Admin
  # 次に原曲を付けるアルバムを、ジャケットで見分けられる形にしたもの。
  NextAlbum = Data.define(:jan_code, :name, :circle_name, :image_url, :missing_tracks_count) do
    def self.for(albums)
      albums = albums.to_a
      catalog = AlbumCatalog.new(albums, image_size: :medium)
      missing_counts = Track.missing_original_songs.where(jan_code: albums.map(&:jan_code)).group(:jan_code).count

      albums.map do |album|
        new(
          jan_code: album.jan_code,
          name: album.display_name,
          circle_name: catalog.circle_name(album),
          image_url: catalog.image_url(album),
          missing_tracks_count: missing_counts.fetch(album.jan_code)
        )
      end
    end
  end
end
