# frozen_string_literal: true

require 'test_helper'

module Admin
  class CoverImagesTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    PAYLOADS = {
      spotify: { images: [640, 300, 64].map { |width| { url: "https://images.example/spotify-#{width}", width: } } },
      apple_music: { attributes: { artwork: { url: 'https://images.example/apple/{w}x{h}bb.jpg' } } },
      ytmusic: { thumbnails: [{ url: 'https://images.example/yt=w120-h120' }, { url: 'https://images.example/yt=w544-h544-l90-rj' }] },
      line_music: { image_url: 'https://images.example/line.jpg' }
    }.freeze

    test 'prefers services in display order and picks an image close to the displayed size' do
      albums = PAYLOADS.keys.each_with_index.to_h do |service, index|
        album = create_catalog_album("979200000001#{index}", services: [])
        PAYLOADS.keys.drop(index).each { |key| create_service_album(key, album, [], name: 'Cover', payload: PAYLOADS.fetch(key)) }
        [service, album.id]
      end

      small = CoverImages.for_albums(albums.values)
      medium = CoverImages.for_albums(albums.values, size: :medium)

      assert_equal 'https://images.example/spotify-64', small[albums[:spotify]]
      assert_equal 'https://images.example/spotify-300', medium[albums[:spotify]]
      assert_equal 'https://images.example/apple/80x80bb.jpg', small[albums[:apple_music]]
      assert_equal 'https://images.example/yt=w300-h300', medium[albums[:ytmusic]]
      assert_equal 'https://images.example/line.jpg', small[albums[:line_music]]
    end

    test 'leaves out albums without any image' do
      album = create_catalog_album('9792000000020', services: %i[spotify])

      assert_empty CoverImages.for_albums([album.id])
    end
  end
end
