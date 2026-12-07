# frozen_string_literal: true

require 'test_helper'

module Admin
  class CatalogSearchTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    setup do
      @album = create_catalog_album('9794000000010', tracks: 2, services: %i[spotify], name: '検索の旅 ～ Search Journey', circle: '検索サークル甲')
      @album.circles << Circle.create!(name: '検索サークル乙')
      create_service_album(:line_music, @album, @album.tracks.order(:isrc).first(1), name: '別名の盤')
      @other = create_catalog_album('9794000000020', services: %i[apple_music], name: '無関係の盤')
    end

    test 'finds albums by the name on any service, circle or JAN' do
      ['search journey', '別名の盤', '検索サークル乙', '979400000001'].each do |query|
        assert_equal [@album], search('albums', query), query
      end
    end

    test 'finds tracks by track name, album name, circle or code' do
      first, second = @album.tracks.order(:isrc).to_a
      LineMusicTrack.unscoped.find_by!(track: first).update!(name: 'ひとつだけの曲名')

      assert_equal [first], search('tracks', 'ひとつだけ')
      assert_equal [second], search('tracks', second.isrc)
      ['別名の盤', '検索サークル甲', @album.jan_code].each do |query|
        assert_equal [first, second], search('tracks', query).sort_by(&:isrc), query
      end
    end

    test 'requires every word and accepts full-width spaces and any wave dash' do
      assert_equal [@album], search('albums', '検索サークル甲　旅 ~ journey')
      assert_equal [@album], search('albums', '旅 〜')
      assert_empty search('albums', '検索サークル甲 無関係')
    end

    test 'treats LIKE wildcards as plain characters' do
      assert_empty search('albums', '検索%旅')
    end

    test 'returns a record once even when several names match' do
      assert_equal 1, Resource.find!('albums').search(Album.all, '検索サークル').count
    end

    test 'ignores names of Spotify albums kept only as history' do
      SpotifyAlbum.unscoped.find_by!(album: @album).update!(active: false)

      assert_empty search('albums', 'Search Journey')
    end

    private

    def search(key, query)
      resource = Resource.find!(key)
      resource.search(resource.model_class.all, query).to_a
    end
  end
end
