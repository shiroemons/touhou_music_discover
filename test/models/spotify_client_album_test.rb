# frozen_string_literal: true

require 'test_helper'

module SpotifyClient
  class AlbumTest < ActiveSupport::TestCase
    test 'searches albums with Spotify search limit and paginates by returned size' do
      calls = []
      processed_ids = []
      page_offsets = []
      first_page = page_body(
        Array.new(SpotifyClient::Album::SEARCH_LIMIT) { |index| simplified_album_body("search-page-1-#{index}") },
        next_url: 'https://api.spotify.com/v1/search/next'
      )
      second_page = page_body([simplified_album_body('search-page-2-0')])

      album_api = Class.new do
        define_singleton_method(:search) do |_query, **options|
          calls << options
          SpotifyApi::Page.build(options.fetch(:offset).zero? ? first_page : second_page)
        end
      end

      with_spotify_album_processor(->(album) { processed_ids << album.id }) do
        stub_const(SpotifyApi, :Album, album_api) do
          SpotifyClient::Album.search_and_save_albums('label:test year:2026', 2026) { |offset| page_offsets << offset }
        end
      end

      assert_equal [SpotifyClient::Album::SEARCH_LIMIT], page_offsets
      assert_equal(
        [SpotifyClient::Album::SEARCH_LIMIT, SpotifyClient::Album::SEARCH_LIMIT],
        calls.map { |call| call.fetch(:limit) }
      )
      assert_equal(
        [0, SpotifyClient::Album::SEARCH_LIMIT],
        calls.map { |call| call.fetch(:offset) }
      )
      assert_equal(
        (first_page['items'] + second_page['items']).map { |item| item['id'] },
        processed_ids
      )
    end

    test '今年から2000年まで新しい年順に検索し、処理した年数で進捗を知らせる' do
      updates = []
      searched_years = []

      searcher = Class.new do
        define_singleton_method(:search) do |query, offset:, limit:|
          searched_years << query if offset.zero?
          count = offset.zero? ? limit : 0
          SpotifyApi::Page.build('items' => Array.new(count) { |i| { 'id' => "#{query}-#{i}" } })
        end
      end
      stub_const(SpotifyApi, :Album, searcher) do
        with_spotify_album_processor(->(_album) {}) do
          result = Album::Collection.new(progress_callback: ->(**attrs) { updates << attrs }, sleeper: ->(_) {}).call

          assert_predicate result, :success?
        end
      end

      years = (2000..Time.zone.today.year).to_a.reverse

      assert_equal(years.map { |year| "#{Album::KEYWORD} year:#{year}" }, searched_years)
      assert_equal(
        { current: 0, total: years.size, message: 'Spotify アルバムを取得しています', reset: true },
        updates.first
      )
      assert_equal years.size, updates.last.fetch(:current)
      assert_equal years.size, updates.last.fetch(:total)
      assert_includes updates.last.fetch(:message), '2000年'
      page = updates.find { it[:message].include?("#{years.second}年の検索結果を10件処理済み") }

      assert_equal 1, page.fetch(:current)
      assert_equal years.size, page.fetch(:total)
    end

    test '検索の429では該当ページだけを再試行し、重複するアルバムは一度だけ取得する' do
      offsets = []
      processed = []
      api = Class.new do
        define_singleton_method(:search) do |_, limit:, offset:|
          offsets << offset
          raise SpotifyApi::RateLimitError.new('制限', retry_after: 2) if offsets.size == 2

          ids = offset.zero? ? Array.new(limit) { |i| "id-#{i}" } : %w[id-9 last]
          SpotifyApi::Page.build('items' => ids.map { |id| { 'id' => id } })
        end
      end
      waits = []
      stub_const(SpotifyApi, :Album, api) do
        with_spotify_album_processor(->(album) { processed << album.id }) do
          Album::Collection.new(sleeper: ->(delay) { waits << delay }).search_year('label:test year:2026', 2026)
        end
      end

      assert_equal [0, 10, 10], offsets
      assert_equal [1, 2], waits
      assert_equal 11, processed.size
      assert_equal 'last', processed.last
    end

    test '連続タイムアウトは対象アルバムの3回で打ち切り、古い年へ進まない' do
      api, calls = fake_album_api(search_page: page_body(%w[first slow last].map { simplified_album_body(it) }))
      attempts = []
      processor = lambda do |album|
        attempts << album.id
        raise Faraday::TimeoutError if album.id == 'slow'
      end
      stub_const(SpotifyApi, :Album, api) do
        with_spotify_album_processor(processor) do
          result = Album::Collection.new(sleeper: ->(_) {}).call

          assert_predicate result, :failed?
          assert_equal 1, result.processed_albums
          assert_equal 'slow', result.failures.sole.album_id
          assert_equal Time.zone.today.year, result.remaining_years.first
          assert_equal 1, calls[:search].size
          assert_equal %w[first slow slow slow], attempts
        end
      end
    end

    test '詳細のクォータ超過で直ちに止まり、次回は未完了ページから再開して完走後に位置を消す' do
      year = Time.zone.today.year
      query = "#{Album::KEYWORD} year:#{year}"
      searches = []
      api = Class.new do
        define_singleton_method(:search) do |keyword, offset:, limit:|
          searches << [keyword, offset]
          ids = if searches.one?
                  Array.new(limit, &:to_s)
                elsif keyword == query
                  %w[affected last]
                else
                  []
                end
          SpotifyApi::Page.build('items' => ids.map { |id| { 'id' => id } })
        end
      end
      attempts = []
      processor = lambda do |album|
        attempts << album.id
        next unless album.id == 'affected' && attempts.count('affected') == 1

        raise SpotifyApi::QuotaExceededError.new('Too many requests', status: 429, retry_after: 7200)
      end
      stub_const(Album::Checkpoint, :KEY, "test:#{SecureRandom.uuid}") do
        stub_const(SpotifyApi, :Album, api) do
          with_spotify_album_processor(processor) do
            stopped = Album.fetch_touhou_albums

            assert_predicate stopped, :interrupted?
            assert_includes stopped.message, 'offset=10 ID=affected HTTP 429 クォータ超過（QUOTA_EXCEEDED） Retry-After 7200秒'
            assert_equal [[query, 0], [query, 10]], searches
            assert_equal 'affected', attempts.last
            assert_equal [year, 10], Album::Checkpoint.new.position
            assert_predicate Album.fetch_touhou_albums, :success?
            assert_equal [query, 10], searches.third
            assert_equal %w[affected affected last], attempts.last(3)
            assert_nil Album::Checkpoint.new.position
          end
        end
      ensure
        RedisPool.get.del(Album::Checkpoint::KEY)
      end
    end

    test '再開位置があっても明示的な再取得や年越し後は最新年を優先する' do
      stub_const(Album::Checkpoint, :KEY, "test:#{SecureRandom.uuid}") do
        checkpoint = Album::Checkpoint.new
        checkpoint.with_lock { checkpoint.save(2016, 50) }

        travel_to(Time.zone.local(Time.zone.today.year + 1, 1, 1)) do
          assert_nil Album::Checkpoint.new.position
        end
        api, calls = fake_album_api(search_page: page_body([]))

        stub_const(SpotifyApi, :Album, api) do
          assert_predicate Album.fetch_touhou_albums(restart: true), :success?
        end

        assert_equal "#{Album::KEYWORD} year:#{Time.zone.today.year}", calls[:search].first[:query]
        assert_equal 0, calls[:search].first[:options][:offset]
      ensure
        RedisPool.get.del(Album::Checkpoint::KEY)
      end
    end

    test '別の取得が実行中なら停止し、新しい所有者の再開位置を古い処理が上書きできない' do
      stub_const(Album::Checkpoint, :KEY, "test:#{SecureRandom.uuid}") do
        first = Album::Checkpoint.new
        second = Album::Checkpoint.new
        first.with_lock do
          assert_raises(Album::Checkpoint::Busy) { Album.fetch_touhou_albums }
          RedisPool.get.del("#{Album::Checkpoint::KEY}:lock")
          second.with_lock do
            second.save(2020, 30)

            assert_raises(Album::Checkpoint::Busy) { first.clear }
            assert_equal [2020, 30], second.position
          end
        end
      ensure
        RedisPool.get.del(Album::Checkpoint::KEY)
      end
    end

    test 'ページの進捗通知が失敗した年を処理済みにしない' do
      callback = lambda do |message:, **|
        raise '進捗の保存に失敗' if message.include?('10件処理済み')
      end
      api, = fake_album_api(search_page: page_body(Array.new(10) { |i| simplified_album_body("id-#{i}") }))
      stub_const(SpotifyApi, :Album, api) do
        error = assert_raises(RuntimeError) do
          with_spotify_album_processor(->(_album) {}) { Album::Collection.new(progress_callback: callback).call }
        end

        assert_equal '進捗の保存に失敗', error.message
      end
    end

    test 'continues searching after a full page with no next URL at the 100 result boundary' do
      offsets = []
      processed_ids = []
      album_api = Class.new do
        define_singleton_method(:search) do |_query, **options|
          offset = options.fetch(:offset)
          offsets << offset
          count = offset < 100 ? 10 : 1
          SpotifyApi::Page.build(
            'items' => Array.new(count) { |index| { 'id' => "album-#{offset + index}" } },
            'next' => nil,
            'total' => offset < 100 ? 100 : 101
          )
        end
      end

      with_spotify_album_processor(->(album) { processed_ids << album.id }) do
        stub_const(SpotifyApi, :Album, album_api) do
          SpotifyClient::Album.search_and_save_albums('label:test year:2024', 2024)
        end
      end

      assert_equal (0..100).step(10).to_a, offsets
      assert_equal 101, processed_ids.uniq.size
      assert_includes processed_ids, 'album-100'
    end

    test 'does not search albums that already have inactive Spotify albums' do
      jan_code = "spotify-jan-skip-#{SecureRandom.hex(4)}"
      album = create_album_with_apple_music(jan_code:)
      SpotifyAlbum.create!(
        album:,
        spotify_id: "inactive-#{jan_code}",
        album_type: 'album',
        name: 'Inactive Spotify Album',
        label: ::Album::TOUHOU_MUSIC_LABEL,
        active: false,
        payload: { 'available_markets' => ['JP'] }
      )

      scope = SpotifyClient::Album.send(:missing_spotify_albums_with_apple_music)

      assert_empty scope.where(id: album.id)
    end

    # 検索結果の簡易オブジェクトには label / external_ids が無いため、そのまま保存すると
    # レーベル判定と UPC 照合が壊れる。新規アルバムはフル取得してから保存すること。
    test 'native backend fetches the full album for search results that lack label' do
      jan_code = "native-full-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      album_api, album_calls = fake_album_api(
        find_results: { spotify_id => full_album_body(spotify_id:, jan_code:, tracks: [simplified_track_body(1)]) },
        search_page: page_body([simplified_album_body(spotify_id)]),
        tracks_pages: [page_body([simplified_track_body(1)])]
      )
      track_api, track_calls = fake_track_api({ 'track-1' => full_track_body(1, spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          assert_difference -> { SpotifyAlbum.unscoped.count }, 1 do
            SpotifyClient::Album.search_and_save_albums('label:test year:2026', 2026)
          end
        end
      end

      spotify_album = SpotifyAlbum.unscoped.find_by!(spotify_id:)

      assert_equal ::Album::TOUHOU_MUSIC_LABEL, spotify_album.label
      assert_equal jan_code, spotify_album.album.jan_code
      assert_equal [spotify_id], called_ids(album_calls[:find])
      assert_equal %w[track-1], called_ids(track_calls)
      assert_equal ['ISRC0001'], spotify_album.spotify_tracks.map(&:isrc)
    end

    # クォータ回帰テスト: 既存の SpotifyAlbum は API を叩き直さず再利用する。
    test 'native backend does not refetch an album that is already saved' do
      spotify_album = create_spotify_album(total_tracks: 1)
      album_api, album_calls = fake_album_api(
        tracks_pages: [page_body([simplified_track_body(1)])]
      )
      track_api, _track_calls = fake_track_api({ 'track-1' => full_track_body(1, spotify_album.spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.process_album(SpotifyApi::Response.build(simplified_album_body(spotify_album.spotify_id)))
        end
      end

      assert_empty album_calls[:find]
      assert_equal [spotify_album.spotify_id], called_ids(album_calls[:tracks])
      assert_equal ['ISRC0001'], spotify_album.spotify_tracks.reload.map(&:isrc)
    end

    test '楽曲の途中でクォータを使い切っても保存済みの曲は再取得しない' do
      edition = create_spotify_album(total_tracks: 2)
      album = SpotifyApi::Response.build(simplified_album_body(edition.spotify_id))
      page = page_body([simplified_track_body(1), simplified_track_body(2)])
      album_api, = fake_album_api(tracks_pages: [page, page])
      tracks = { 'track-1' => full_track_body(1, edition.spotify_id), 'track-2' => full_track_body(2, edition.spotify_id) }
      attempts = []
      track_api = Class.new do
        define_singleton_method(:find) do |id|
          attempts << id
          raise SpotifyApi::QuotaExceededError.new('Too many requests', status: 429) if attempts.size == 2

          SpotifyApi::Response.build(tracks.fetch(id))
        end
      end
      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          assert_raises(SpotifyApi::QuotaExceededError) { Album.process_album(album) }
          assert_equal ['track-1'], edition.spotify_tracks.reload.map(&:spotify_id)
          assert_equal :complete, Album.process_album(album)
          assert_equal %w[track-1 track-2 track-2], attempts
        end
      end
    end

    # クォータ回帰テスト: 既に保存済みのトラックはフル取得し直さない。
    # 取得し直して上書きすると、簡易オブジェクトの payload で ISRC が失われる。
    test 'native backend fetches only tracks that are not saved yet' do
      spotify_album = create_spotify_album(total_tracks: 2)
      create_spotify_track(spotify_album, 1)
      album_api, _album_calls = fake_album_api(
        tracks_pages: [page_body([simplified_track_body(1), simplified_track_body(2)])]
      )
      track_api, track_calls = fake_track_api({ 'track-2' => full_track_body(2, spotify_album.spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          assert_difference -> { SpotifyTrack.unscoped.count }, 1 do
            SpotifyClient::Album.process_album(SpotifyApi::Response.build(simplified_album_body(spotify_album.spotify_id)))
          end
        end
      end

      assert_equal %w[track-2], called_ids(track_calls)
    end

    test '外部親の異なる曲が混在していても、正しい版が揃っていれば追加取得しない' do
      edition = create_spotify_album(total_tracks: 1)
      create_spotify_track(edition, 1)
      wrong = create_spotify_track(edition, 2)
      wrong.update!(payload: full_track_body(2, 'another-edition'))
      album_api, calls = fake_album_api

      stub_const(SpotifyApi, :Album, album_api) do
        SpotifyClient::Album.process_album(SpotifyApi::Response.build(simplified_album_body(edition.spotify_id)))
      end

      assert_empty calls[:tracks]
      assert_predicate edition.reload, :complete_tracks?
    end

    test '指定した曲と違うIDが返った場合は保存しない' do
      edition = create_spotify_album(total_tracks: 1)
      album_api, = fake_album_api(tracks_pages: [page_body([simplified_track_body(1)])])
      other = full_track_body(1, edition.spotify_id).merge('id' => 'other')
      track_api, = fake_track_api({ 'track-1' => other })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          assert_no_difference 'SpotifyTrack.count' do
            SpotifyClient::Album.process_album(SpotifyApi::Response.build(simplified_album_body(edition.spotify_id)))
          end
        end
      end
    end

    test 'native backend pages through albums with more than one page of tracks' do
      jan_code = "native-paging-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      first_page_tracks = (1..SpotifyClient::Album::LIMIT).map { |number| simplified_track_body(number) }
      album_body = full_album_body(
        spotify_id:,
        jan_code:,
        total_tracks: SpotifyClient::Album::LIMIT + 1,
        tracks: first_page_tracks,
        tracks_next: 'https://api.spotify.com/v1/albums/next'
      )
      album_api, album_calls = fake_album_api(
        find_results: { spotify_id => album_body },
        tracks_pages: [
          page_body(first_page_tracks, next_url: 'https://api.spotify.com/v1/albums/next'),
          page_body([simplified_track_body(SpotifyClient::Album::LIMIT + 1)])
        ]
      )
      track_api, _track_calls = fake_track_api(
        (1..(SpotifyClient::Album::LIMIT + 1)).index_with { |number| full_track_body(number, spotify_id) }
                                             .transform_keys { |number| "track-#{number}" }
      )

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.fetch_and_process_album(spotify_id)
        end
      end

      spotify_album = SpotifyAlbum.unscoped.find_by!(spotify_id:)

      assert_equal SpotifyClient::Album::LIMIT + 1, spotify_album.spotify_tracks.count
      assert_equal(
        [
          { id: spotify_id, options: { limit: SpotifyClient::Album::LIMIT, offset: 0 } },
          { id: spotify_id, options: { limit: SpotifyClient::Album::LIMIT, offset: SpotifyClient::Album::LIMIT } }
        ],
        album_calls[:tracks]
      )
    end

    # GET /albums/{id} に tracks が埋め込まれていても、relinking (下記の回帰テスト参照)
    # で canonical でない ID になり得るため信用せず、必ず専用の /albums/{id}/tracks を呼ぶ。
    test 'native backend always calls the tracks endpoint even when tracks are embedded' do
      jan_code = "native-embedded-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      album_api, album_calls = fake_album_api(
        find_results: { spotify_id => full_album_body(spotify_id:, jan_code:, tracks: [simplified_track_body(1)]) },
        tracks_pages: [page_body([simplified_track_body(1)])]
      )
      track_api, _track_calls = fake_track_api({ 'track-1' => full_track_body(1, spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.fetch_and_process_album(spotify_id)
        end
      end

      assert_equal [spotify_id], called_ids(album_calls[:tracks])
      assert_equal 1, SpotifyAlbum.unscoped.find_by!(spotify_id:).spotify_tracks.count
    end

    # クォータ回帰テストではない: 既存の SpotifyAlbum でも GET /albums/{id} に埋め込まれた
    # tracks は信用せず、/albums/{id}/tracks を必ず呼び直す。
    test 'native backend always calls the tracks endpoint for an album that is already saved' do
      spotify_album = create_spotify_album(total_tracks: 1)
      spotify_id = spotify_album.spotify_id
      album_api, album_calls = fake_album_api(
        find_results: {
          spotify_id => full_album_body(spotify_id:, jan_code: spotify_album.album.jan_code, tracks: [simplified_track_body(1)])
        },
        tracks_pages: [page_body([simplified_track_body(1)])]
      )
      track_api, _track_calls = fake_track_api({ 'track-1' => full_track_body(1, spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.fetch_and_process_album(spotify_id)
        end
      end

      assert_equal [spotify_id], called_ids(album_calls[:tracks])
      assert_equal ['ISRC0001'], spotify_album.spotify_tracks.reload.map(&:isrc)
    end

    # 回帰テスト: GET /albums/{id} に埋め込まれた tracks は track relinking により
    # canonical ではない ID (linked_from 付き) で返ることがある。埋め込みを再利用すると
    # 既存の canonical ID と食い違い、同じ曲が重複保存される。
    test 'native backend saves the canonical track id even when the embedded tracks are relinked' do
      jan_code = "native-relinked-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      relinked_track = simplified_track_body(1).merge(
        'id' => 'relinked-track-1',
        'linked_from' => { 'id' => 'track-1' }
      )
      album_api, album_calls = fake_album_api(
        find_results: { spotify_id => full_album_body(spotify_id:, jan_code:, tracks: [relinked_track]) },
        tracks_pages: [page_body([simplified_track_body(1)])]
      )
      track_api, track_calls = fake_track_api({ 'track-1' => full_track_body(1, spotify_id) })

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.fetch_and_process_album(spotify_id)
        end
      end

      spotify_album = SpotifyAlbum.unscoped.find_by!(spotify_id:)

      assert_equal 1, album_calls[:tracks].size
      assert_equal %w[track-1], called_ids(track_calls)
      assert_equal ['track-1'], spotify_album.spotify_tracks.map(&:spotify_id)
    end

    # next はあるのに items が空という異常応答でページングが止まることを保証する。
    test 'native backend stops paging tracks when a page has no items' do
      jan_code = "native-empty-page-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      first_page_tracks = (1..SpotifyClient::Album::LIMIT).map { |number| simplified_track_body(number) }
      album_api, album_calls = fake_album_api(
        find_results: {
          spotify_id => full_album_body(
            spotify_id:,
            jan_code:,
            total_tracks: SpotifyClient::Album::LIMIT + 1,
            tracks: first_page_tracks,
            tracks_next: 'https://api.spotify.com/v1/albums/next'
          )
        },
        tracks_pages: [
          page_body(first_page_tracks, next_url: 'https://api.spotify.com/v1/albums/next'),
          page_body([], next_url: 'https://api.spotify.com/v1/albums/next2')
        ]
      )
      track_api, _track_calls = fake_track_api(
        (1..SpotifyClient::Album::LIMIT).index_with { |number| full_track_body(number, spotify_id) }
                                        .transform_keys { |number| "track-#{number}" }
      )

      stub_const(SpotifyApi, :Album, album_api) do
        stub_const(SpotifyApi, :Track, track_api) do
          SpotifyClient::Album.fetch_and_process_album(spotify_id)
        end
      end

      assert_equal 2, album_calls[:tracks].size
      assert_equal SpotifyClient::Album::LIMIT, SpotifyAlbum.unscoped.find_by!(spotify_id:).spotify_tracks.count
    end

    # 検索側も next はあるのに items が空という異常応答で止まる。
    test 'native backend stops searching albums when a page has no items' do
      calls = []
      search_pages = [
        page_body([], next_url: 'https://api.spotify.com/v1/search/next'),
        page_body([], next_url: nil)
      ]

      album_api = Class.new do
        define_singleton_method(:search) do |query, **options|
          calls << { query:, options: }
          SpotifyApi::Page.build(search_pages.shift)
        end
      end

      stub_const(SpotifyApi, :Album, album_api) do
        SpotifyClient::Album.search_and_save_albums('label:test year:2026', 2026)
      end

      assert_equal 1, calls.size
    end

    # #559 回帰テスト: market を渡すと available_markets が返らなくなり、
    # 配信中のアルバムが「配信終了」と誤判定される。
    test 'native backend never passes market to the album endpoints' do
      jan_code = "native-market-#{SecureRandom.hex(4)}"
      spotify_id = "album-#{jan_code}"
      album_api, album_calls = fake_album_api(
        find_results: { spotify_id => full_album_body(spotify_id:, jan_code:, tracks: []) },
        search_page: page_body([simplified_album_body(spotify_id)])
      )

      stub_const(SpotifyApi, :Album, album_api) do
        SpotifyClient::Album.search_and_save_albums('label:test year:2026', 2026)
      end

      assert_equal [{}], called_options(album_calls[:find])
      album_calls[:search].each do |call|
        assert_not call.fetch(:options).key?(:market)
      end
    end

    # upc: 検索の結果も簡易オブジェクトなので、候補をフル取得してから UPC を照合する。
    test 'native backend matches JAN codes against fully fetched candidates' do
      jan_code = "native-jan-#{SecureRandom.hex(4)}"
      album = create_album_with_apple_music(jan_code:)
      album_api, album_calls = fake_album_api(
        find_results: {
          'album-other' => full_album_body(spotify_id: 'album-other', jan_code: 'other-jan', total_tracks: 0, tracks: []),
          'album-match' => full_album_body(spotify_id: 'album-match', jan_code:, total_tracks: 0, tracks: [])
        },
        search_page: page_body([simplified_album_body('album-other'), simplified_album_body('album-match')])
      )

      target_scope = ::Album.where(id: album.id).includes(:apple_music_album)
      with_missing_spotify_album_scope(target_scope) do
        stub_const(SpotifyApi, :Album, album_api) do
          assert_difference -> { SpotifyAlbum.unscoped.count }, 1 do
            @result = SpotifyClient::Album.fetch_missing_albums_by_apple_music_jan(sleep_interval: 0)
          end
        end
      end

      assert_equal 1, @result[:created]
      assert_equal 0, @result[:errors]
      assert_equal "upc:#{jan_code}", album_calls[:search].last.fetch(:query)
      assert_equal 'album-match', SpotifyAlbum.unscoped.find_by!(album:).spotify_id
    end

    # #559 回帰テスト: Spotify は GET /albums/{id} から available_markets を段階的に削除しており、
    # 空で返ってきても配信終了を意味しない。そのまま payload を上書きすると jp_available? が
    # 反転し、preferred_active_album が正しいアルバムを非アクティブにしてしまう。
    test 'native backend keeps existing available_markets when the fetched album has none' do
      spotify_album = create_spotify_album(total_tracks: 1, payload: { 'available_markets' => %w[JP US] })
      spotify_id = spotify_album.spotify_id
      degraded_body = full_album_body(spotify_id:, jan_code: spotify_album.album.jan_code, tracks: []).except('available_markets')
      album_api, _album_calls = fake_album_api(find_results: { spotify_id => degraded_body })

      stub_const(SpotifyApi, :Album, album_api) do
        SpotifyClient::Album.update_albums([spotify_album])
      end

      assert_equal %w[JP US], spotify_album.reload.payload['available_markets']
      assert_equal 'Full Album', spotify_album.payload['name']
      assert_predicate spotify_album, :jp_available?
    end

    private

    def create_album_with_apple_music(jan_code:)
      ::Album.create!(jan_code:).tap do |album|
        AppleMusicAlbum.create!(
          album:,
          apple_music_id: "apple-#{jan_code}",
          name: 'Apple Music Album',
          label: ::Album::TOUHOU_MUSIC_LABEL,
          url: 'https://music.apple.com/test',
          release_date: Date.new(2026, 1, 1),
          total_tracks: 0,
          payload: {}
        )
      end
    end

    def create_spotify_album(total_tracks:, payload: { 'available_markets' => ['JP'] })
      jan_code = "native-existing-#{SecureRandom.hex(4)}"
      album = ::Album.create!(jan_code:)
      SpotifyAlbum.create!(
        album:,
        spotify_id: "album-#{jan_code}",
        album_type: 'album',
        name: 'Existing Spotify Album',
        label: ::Album::TOUHOU_MUSIC_LABEL,
        total_tracks:,
        payload:
      )
    end

    def create_spotify_track(spotify_album, number)
      track = ::Track.create!(jan_code: spotify_album.album.jan_code, isrc: format('ISRC%04d', number))
      spotify_album.album.tracks << track
      SpotifyTrack.create!(
        album: spotify_album.album,
        spotify_album:,
        track:,
        spotify_id: "track-#{number}",
        name: "Track #{number}",
        label: spotify_album.label,
        disc_number: 1,
        track_number: number,
        duration_ms: 1000,
        url: "https://open.spotify.com/track/track-#{number}",
        payload: full_track_body(number, spotify_album.spotify_id)
      )
    end

    # GET /search が返す簡易オブジェクト。label と external_ids を持たない。
    def simplified_album_body(spotify_id)
      {
        'id' => spotify_id,
        'album_type' => 'album',
        'name' => 'Simplified Album',
        'external_urls' => { 'spotify' => "https://open.spotify.com/album/#{spotify_id}" },
        'total_tracks' => 1,
        'release_date' => '2026-01-01',
        'artists' => []
      }
    end

    def full_album_body(spotify_id:, jan_code:, tracks:, total_tracks: 1, tracks_next: nil)
      {
        'id' => spotify_id,
        'album_type' => 'album',
        'name' => 'Full Album',
        'label' => ::Album::TOUHOU_MUSIC_LABEL,
        'external_ids' => { 'upc' => jan_code },
        'external_urls' => { 'spotify' => "https://open.spotify.com/album/#{spotify_id}" },
        'total_tracks' => total_tracks,
        'release_date' => '2026-01-01',
        'artists' => [],
        'available_markets' => ['JP'],
        'tracks' => page_body(tracks, next_url: tracks_next)
      }
    end

    # GET /albums/{id}/tracks が返す簡易オブジェクト。external_ids (ISRC) を持たない。
    def simplified_track_body(number)
      {
        'id' => "track-#{number}",
        'name' => "Track #{number}",
        'disc_number' => 1,
        'track_number' => number,
        'duration_ms' => 1000,
        'external_urls' => { 'spotify' => "https://open.spotify.com/track/track-#{number}" }
      }
    end

    def full_track_body(number, album_id)
      simplified_track_body(number).merge('external_ids' => { 'isrc' => format('ISRC%04d', number) }, 'album' => { 'id' => album_id })
    end

    def page_body(items, next_url: nil)
      {
        'items' => items,
        'total' => items.size,
        'limit' => SpotifyClient::Album::LIMIT,
        'offset' => 0,
        'next' => next_url
      }
    end

    def called_ids(calls)
      calls.map { |call| call.fetch(:id) }
    end

    def called_options(calls)
      calls.map { |call| call.fetch(:options) }
    end

    def fake_album_api(find_results: {}, search_page: nil, tracks_pages: [])
      calls = { find: [], search: [], tracks: [] }
      remaining_tracks_pages = tracks_pages.dup

      klass = Class.new do
        define_singleton_method(:find) do |id, **options|
          calls[:find] << { id:, options: }
          SpotifyApi::Response.build(find_results.fetch(id))
        end

        define_singleton_method(:find_many) do |ids, **options|
          ids.map { |id| find(id, **options) }
        end

        define_singleton_method(:search) do |query, **options|
          calls[:search] << { query:, options: }
          SpotifyApi::Page.build(search_page)
        end

        define_singleton_method(:tracks) do |id, **options|
          calls[:tracks] << { id:, options: }
          SpotifyApi::Page.build(remaining_tracks_pages.shift)
        end
      end

      [klass, calls]
    end

    def fake_track_api(find_results)
      calls = []

      klass = Class.new do
        define_singleton_method(:find) do |id, **options|
          calls << { id:, options: }
          SpotifyApi::Response.build(find_results.fetch(id))
        end
      end

      [klass, calls]
    end

    def with_missing_spotify_album_scope(scope)
      singleton_class = SpotifyClient::Album.singleton_class
      original_method = SpotifyClient::Album.method(:missing_spotify_albums_with_apple_music)

      singleton_class.define_method(:missing_spotify_albums_with_apple_music) { scope }
      singleton_class.send(:private, :missing_spotify_albums_with_apple_music)
      yield
    ensure
      singleton_class.define_method(:missing_spotify_albums_with_apple_music, original_method)
      singleton_class.send(:private, :missing_spotify_albums_with_apple_music)
    end

    def with_spotify_album_processor(processor)
      backend = SpotifyClient::Album::NativeBackend
      singleton_class = backend.singleton_class
      original_method = backend.method(:process_album)

      singleton_class.define_method(:process_album) { |album| processor.call(album) }
      yield
    ensure
      singleton_class.define_method(:process_album, original_method)
    end
  end
end
