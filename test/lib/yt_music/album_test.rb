# frozen_string_literal: true

require 'test_helper'

module YtMusic
  class AlbumTest < ActiveSupport::TestCase
    FakeTrack = Struct.new(:playable) do
      def playable?
        playable
      end
    end

    test '曲の一部や画像が取得不能なら縮退と判定する' do
      response = build_response(artist_texts: ['Artist'], track_artist_texts: [nil, nil])
      renderer = response.dig('contents', 'twoColumnBrowseResultsRenderer')
      shelf = renderer.dig('secondaryContents', 'sectionListRenderer', 'contents', 0, 'musicShelfRenderer')
      original = shelf['contents']
      [nil, 'invalid', [], [nil]].each do |invalid|
        shelf['contents'] = original

        assert_predicate Album.new(response.deep_dup.tap { |copy| Album.extract_header(copy)['thumbnail'] = invalid }), :degraded?
        shelf['contents'] = invalid

        assert_predicate Album.new(response), :degraded?
      end
      shelf['contents'] = [build_track_item(nil), { 'musicResponsiveListItemRenderer' => false }]

      assert_predicate Album.new(response), :degraded?
    end

    test 'degraded? is true when no tracks are playable' do
      album = build_album_with_tracks([FakeTrack.new(false), FakeTrack.new(false)])

      assert_predicate album, :degraded?
    end

    test 'degraded? is true when tracks is empty' do
      album = build_album_with_tracks([])

      assert_predicate album, :degraded?
    end

    test 'degraded? is true when tracks is nil' do
      album = build_album_with_tracks(nil)

      assert_predicate album, :degraded?
    end

    test 'playable_track_count counts only playable tracks' do
      album = build_album_with_tracks([FakeTrack.new(true), FakeTrack.new(true), FakeTrack.new(false)])

      assert_equal 2, album.playable_track_count
    end

    test 'playable_track_count is 0 when tracks is nil' do
      album = build_album_with_tracks(nil)

      assert_equal 0, album.playable_track_count
    end

    test 'playable_track_count is 0 when tracks is empty' do
      album = build_album_with_tracks([])

      assert_equal 0, album.playable_track_count
    end

    test 'degraded? is false via real Track parsing when playlist_id is missing on every track' do
      response = build_response(
        artist_texts: ['Album Artist'],
        track_artist_texts: [nil, nil],
        track_playlist_ids: [nil, nil]
      )

      album = Album.new(response)

      assert_equal [nil, nil], album.tracks.map(&:playlist_id)
      assert(album.tracks.all? { |track| track.video_id.present? && track.track_number.to_i.positive? })
      assert_not album.degraded?
    end

    test 'tracks without their own artist column inherit the album artists' do
      response = build_response(
        artist_texts: ['Album Artist'],
        track_artist_texts: [nil, nil]
      )

      album = Album.new(response)

      assert_equal ['Album Artist'], album.artists.map(&:name)
      album.tracks.each do |track|
        assert_equal album.artists, track.artists
      end
    end

    test 'missing straplineTextOne still sets tracks, thumbnails and playlist_url, with artists empty' do
      response = build_response(artist_texts: nil, track_artist_texts: [nil])

      album = Album.new(response)

      assert_equal [], album.artists
      assert_equal 1, album.tracks.size
      assert_equal 1, album.thumbnails.size
      assert_equal 'https://music.youtube.com/playlist?list=test', album.playlist_url
    end

    test 'find returns nil without raising when the response has neither contents nor error (deleted/unwatchable album)' do
      response = { 'responseContext' => {}, 'trackingParams' => 'xxx', 'microformat' => {} }

      result = nil
      with_stubbed_base_find(response) do
        result = Album.find('MPREb_dummy')
      end

      assert_nil result
    end

    test 'find returns nil when the response has an error key' do
      response = { 'error' => { 'code' => 404 } }

      result = nil
      with_stubbed_base_find(response) do
        result = Album.find('MPREb_dummy')
      end

      assert_nil result
    end

    test 'find returns an Album instance for a normal response' do
      response = build_response(artist_texts: ['Album Artist'], track_artist_texts: [nil, nil])

      result = nil
      with_stubbed_base_find(response) do
        result = Album.find('MPREb_dummy')
      end

      assert_instance_of Album, result
    end

    test 'search_songs delegates to the base search with the songs filter' do
      calls = []
      result = Object.new
      search = lambda do |query, filter|
        calls << [query, filter]
        result
      end

      with_stubbed_base_method(:search, search) do
        assert_same result, Album.search_songs('sine nomine 東方LostWord')
      end

      assert_equal [['sine nomine 東方LostWord', 'songs']], calls
    end

    private

    def with_stubbed_base_method(method_name, replacement)
      singleton_class = YtMusic::Base.singleton_class
      original_method = singleton_class.instance_method(method_name)
      singleton_class.define_method(method_name, replacement)
      yield
    ensure
      singleton_class.define_method(method_name, original_method)
    end

    # YtMusic::Base.findの特異メソッドを一時的に差し替え、Album.find内部の`super(id, 'album')`が
    # 任意のレスポンスを返すようにする。Album.findがsuperで呼ぶのはクラスメソッドのため、
    # stub_constでBase定数自体を差し替えても継承チェーンには影響せず効かない。
    def with_stubbed_base_find(response)
      singleton_class = YtMusic::Base.singleton_class
      original_method = singleton_class.instance_method(:find)
      singleton_class.define_method(:find) { |*_args| response }
      yield
    ensure
      singleton_class.define_method(:find, original_method)
    end

    def build_album_with_tracks(tracks)
      Album.allocate.tap { it.instance_variable_set(:@tracks, tracks) }
    end

    def build_response(artist_texts:, track_artist_texts:, track_playlist_ids: nil)
      strapline = if artist_texts.nil?
                    nil
                  else
                    { 'runs' => artist_texts.map { |text| { 'text' => text } } }
                  end

      header = {
        'title' => { 'runs' => [{ 'text' => 'Album Title' }] },
        'subtitle' => { 'runs' => [{ 'text' => 'アルバム' }, { 'text' => ' • ' }, { 'text' => '2026' }] },
        'straplineTextOne' => strapline,
        'secondSubtitle' => { 'runs' => [{ 'text' => track_artist_texts.size.to_s }, { 'text' => ' • ' }, { 'text' => '10:00' }] },
        'thumbnail' => {
          'musicThumbnailRenderer' => {
            'thumbnail' => { 'thumbnails' => [{ 'url' => 'https://example.com/thumb.jpg', 'width' => 100, 'height' => 100 }] }
          }
        }
      }

      track_playlist_ids ||= Array.new(track_artist_texts.size, 'PLAYLIST')
      track_contents = track_artist_texts.each_with_index.map { |texts, index| build_track_item(texts, playlist_id: track_playlist_ids[index]) }

      {
        'contents' => {
          'twoColumnBrowseResultsRenderer' => {
            'tabs' => [
              {
                'tabRenderer' => {
                  'content' => {
                    'sectionListRenderer' => {
                      'contents' => [
                        { 'musicResponsiveHeaderRenderer' => header }
                      ]
                    }
                  }
                }
              }
            ],
            'secondaryContents' => {
              'sectionListRenderer' => {
                'contents' => [
                  { 'musicShelfRenderer' => { 'contents' => track_contents } }
                ]
              }
            }
          }
        },
        'microformat' => {
          'microformatDataRenderer' => { 'urlCanonical' => 'https://music.youtube.com/playlist?list=test' }
        }
      }
    end

    def build_track_item(artist_texts, playlist_id: 'PLAYLIST')
      flex_columns = [
        {
          'musicResponsiveListItemFlexColumnRenderer' => {
            'text' => { 'runs' => [{ 'text' => 'Track Title', 'navigationEndpoint' => { 'watchEndpoint' => { 'videoId' => 'VIDEO', 'playlistId' => playlist_id } } }] }
          }
        }
      ]
      flex_columns[1] = {
        'musicResponsiveListItemFlexColumnRenderer' => {
          'text' => artist_texts.nil? ? {} : { 'runs' => artist_texts.map { |text| { 'text' => text } } }
        }
      }

      {
        'musicResponsiveListItemRenderer' => {
          'flexColumns' => flex_columns,
          'fixedColumns' => [
            { 'musicResponsiveListItemFixedColumnRenderer' => { 'text' => { 'runs' => [{ 'text' => '3:30' }] } } }
          ],
          'index' => { 'runs' => [{ 'text' => '1' }] }
        }
      }
    end
  end
end
