# frozen_string_literal: true

require 'test_helper'

module Spotify
  class PlaylistsControllerTest < ActionDispatch::IntegrationTest
    # refresh_counts / create の進捗キーが取りうる終了状態。
    FINISHED_STATUSES = %w[completed error].freeze

    setup do
      @original = Original.create!(code: 'TEST_ORIG_PC', title: 'テスト作品', short_title: 'テスト作品',
                                   original_type: :windows, series_order: 9990)
      @song = OriginalSong.create!(code: 'TEST_SONG_PC', original_code: @original.code,
                                   title: 'テスト原曲', track_number: 1, is_duplicate: false)
      @user = User.create!(provider: 'spotify', uid: 'test-user', name: 'test-user',
                           nickname: 'Test User', email: 'test@example.com', image_url: '')
      store_auth_hash
    end

    teardown do
      RedisPool.with do |r|
        r.del(SpotifyApi::UserSession.redis_key(@user.id), "playlist_update:#{@user.id}", "refresh_counts:#{@user.id}")
      end
    end

    def store_auth_hash(expires_at: 1.hour.from_now.to_i)
      hash = {
        'provider' => 'spotify', 'uid' => 'test-user',
        'info' => { 'id' => 'test-user', 'display_name' => 'Test User' },
        'credentials' => { 'token' => 'USER_TOKEN', 'refresh_token' => 'REFRESH_TOKEN',
                           'expires_at' => expires_at, 'expires' => true }
      }
      RedisPool.with { |r| r.set(SpotifyApi::UserSession.redis_key(@user.id), hash.to_json) }
    end

    def log_in
      post '/test_login', params: { user_id: @user.id }
    end

    def me_playlists_body
      spotify_fixture('me_playlists').gsub('PLAYLIST_TITLE_MATCHED', @song.title)
    end

    # /me/playlists にはフォロー中・共同編集のプレイリストも含まれるため、
    # 「一覧に出る」ことは「自分が所有している」ことの証明にならない。原曲名と同名だが
    # 別ユーザーが所有するプレイリストを1件混ぜたレスポンスを作り、index / refresh_counts /
    # PlaylistUpdateService のいずれもこれを自分のものとして扱わないことを固定するために使う。
    def me_playlists_body_with_foreign_playlist
      body = JSON.parse(me_playlists_body)
      body['items'] << {
        'collaborative' => false, 'description' => '',
        'external_urls' => { 'spotify' => 'https://open.spotify.com/playlist/PL_FOREIGN' },
        'href' => 'https://api.spotify.com/v1/playlists/PL_FOREIGN',
        'id' => 'PL_FOREIGN', 'images' => [], 'name' => @song.title,
        'owner' => { 'id' => 'someone-else', 'type' => 'user' },
        'primary_color' => nil, 'public' => true, 'snapshot_id' => 'snapF',
        'tracks' => { 'href' => 'https://api.spotify.com/v1/playlists/PL_FOREIGN/tracks', 'total' => 99 },
        'type' => 'playlist', 'uri' => 'spotify:playlist:PL_FOREIGN'
      }
      body.to_json
    end

    # GET /playlists/{id} のレスポンス。sync_single は所有確認を、refresh_counts は
    # follower 数の取得をこのエンドポイントで行うため、名前・owner.id・件数を
    # テストごとに差し替えられるようにする。
    def playlist_detail_body(id: 'PL_MATCHED', name: @song.title, owner_id: 'test-user',
                             followers: 42, total: 7)
      detail = JSON.parse(
        spotify_fixture('playlist_detail')
          .gsub('PLAYLIST_TITLE_MATCHED', name)
          .gsub('PLAYLIST_OWNER_ID', owner_id)
          .gsub('PLAYLIST_ID', id)
      )
      detail['followers']['total'] = followers
      detail['tracks']['total'] = total
      detail.to_json
    end

    def stub_playlist_items(id, spotify_ids)
      stub_spotify_get("playlists/#{id}/tracks",
                       body: {
                         'items' => spotify_ids.map { |spotify_id| { 'track' => { 'id' => spotify_id } } },
                         'total' => spotify_ids.size,
                         'limit' => 100,
                         'offset' => 0,
                         'next' => nil
                       },
                       query: { 'limit' => '100', 'offset' => '0' })
    end

    # refresh_counts / create は Thread.new で非同期実行されるため、Redis の進捗キーが
    # 終了状態になるまでポーリングして待つ。
    def wait_for_progress(key, timeout: 5)
      deadline = Time.current + timeout
      loop do
        raw = RedisPool.with { |r| r.get(key) }
        info = raw.present? ? JSON.parse(raw) : {}
        return info if FINISHED_STATUSES.include?(info['status'])
        raise "#{key} did not finish within #{timeout}s: #{info.inspect}" if Time.current > deadline

        sleep 0.05
      end
    end

    def wait_for_refresh_counts(timeout: 5)
      wait_for_progress("refresh_counts:#{@user.id}", timeout:)
    end

    def wait_for_playlist_update(timeout: 5)
      wait_for_progress("playlist_update:#{@user.id}", timeout:)
    end

    # @song.code に紐づく SpotifyTrack を1件作る。Album は jan_code (unique, NOT NULL) のみ、
    # Track は album (jan_code経由) と isrc (jan_codeとの複合unique, NOT NULL) が必須、
    # SpotifyTrack は album/spotify_album/track の belongs_to と label が必須なため、
    # sync_single が実際にたどる through 関連を素通りできるよう最小限のレコードを組み立てる。
    def create_spotify_track(spotify_id)
      album = Album.create!(jan_code: "JAN-#{spotify_id}")
      spotify_album = SpotifyAlbum.create!(album:, spotify_id: "SALBUM-#{spotify_id}", album_type: 'album',
                                           name: "テストアルバム #{spotify_id}", label: Album::TOUHOU_MUSIC_LABEL)
      track = Track.create!(album:, isrc: "ISRC-#{spotify_id}")
      TracksOriginalSong.create!(track:, original_song_code: @song.code)
      SpotifyTrack.create!(track:, album:, spotify_album:, spotify_id:, name: "テスト曲 #{spotify_id}",
                           label: Album::TOUHOU_MUSIC_LABEL)
    end

    test 'index redirects to the playlist updates when not logged in' do
      get spotify_playlists_path

      assert_redirected_to spotify_playlist_updates_url
    end

    test 'index redirects to the playlist updates when the session has no stored Spotify credentials' do
      log_in
      RedisPool.with { |r| r.del(SpotifyApi::UserSession.redis_key(@user.id)) }

      get spotify_playlists_path

      assert_redirected_to spotify_playlist_updates_url
    end

    test 'index fetches playlists from Spotify and stores only original-song ones' do
      log_in
      stub = stub_spotify_get('me/playlists', body: me_playlists_body,
                                              query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      assert_response :success
      assert_requested stub
      assert_equal ['PL_MATCHED'], SpotifyPlaylist.pluck(:spotify_id)
      assert_equal @song.code, SpotifyPlaylist.first.original_song_code
      assert_equal 7, SpotifyPlaylist.first.total
    end

    test 'index does not issue per-playlist requests for follower counts' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      assert_response :success
      assert_not_requested :get, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED"
    end

    # /me/playlists にはフォロー中・共同編集のプレイリストも含まれるため、
    # 「一覧に出る」ことは「自分が所有している」ことの証明にならない。原曲名と同名だが
    # 他人が所有するプレイリストを自分のものとして保存してしまわないことを固定する。
    test 'index does not persist a playlist owned by someone else even if the name matches' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body_with_foreign_playlist,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      assert_response :success
      assert_not_includes SpotifyPlaylist.pluck(:spotify_id), 'PL_FOREIGN'
    end

    test 'index shows follower counts from the database' do
      log_in
      SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                              name: @song.title, followers: 42, total: 7, position: 0)

      get spotify_playlists_path

      assert_response :success
      assert_match '42', @response.body
      assert_not_requested :get, %r{/me/playlists}
      assert_select '.cache-notice form.cache-refresh-form[action=?]', spotify_clear_playlists_cache_path, count: 1
      assert_select '.cache-notice input[name=?][value=?]', '_method', 'delete', count: 1
      assert_select '.cache-notice a[href=?]', spotify_clear_playlists_cache_path, count: 0
      assert_select '#playlistTable thead th[scope=?]', 'col', count: 6
    end

    # position は fetch_playlists_from_spotify が API 順を反転してから振っているため、
    # position 0 が原曲順の先頭になる。画面がその原曲順で表示されることを固定する
    # （このテストは DB キャッシュがヒットして早期リターンする経路なので、
    # /me/playlists への Spotify リクエストは発生しない）。
    test 'index renders db-cached playlists in ascending position order' do
      log_in
      SpotifyPlaylist.create!(spotify_id: 'PL_POS0', spotify_user_id: 'test-user',
                              name: '赤より紅い夢', position: 0)
      SpotifyPlaylist.create!(spotify_id: 'PL_POS1', spotify_user_id: 'test-user',
                              name: '生と死のある世界へ', position: 1)

      get spotify_playlists_path

      assert_response :success
      assert_operator @response.body.index('赤より紅い夢'), :<, @response.body.index('生と死のある世界へ')
    end

    test 'save_playlists_to_db updates an existing row instead of leaving it stale' do
      log_in
      SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'other-user',
                              name: 'stale name', total: 0, followers: 5, position: 0)
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      record = SpotifyPlaylist.find_by(spotify_id: 'PL_MATCHED')

      assert_equal 'test-user', record.spotify_user_id
      assert_equal @song.title, record.name
      assert_equal 7, record.total
    end

    test 'playlists are stored in reverse API order so the view renders them API-order' do
      log_in
      # フィクスチャの3件目 (PL_MATCHED_2) も原曲名と一致させるため、"#{@song.title}_2" という
      # 別タイトルの原曲を用意する（me_playlists_body の gsub がプレースホルダの接頭辞を
      # 共有しているため、この命名で自動的に一致する）。
      OriginalSong.create!(code: 'TEST_SONG_PC_2', original_code: @original.code,
                           title: "#{@song.title}_2", track_number: 2, is_duplicate: false)
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      assert_response :success
      assert_equal %w[PL_MATCHED_2 PL_MATCHED], SpotifyPlaylist.order(:position).pluck(:spotify_id)
    end

    test 'index refreshes an expired token before calling the API' do
      log_in
      store_auth_hash(expires_at: 1.hour.ago.to_i)
      token_stub = stub_spotify_token_refresh
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_path

      assert_response :success
      assert_requested token_stub
      stored = JSON.parse(RedisPool.with { |r| r.get(SpotifyApi::UserSession.redis_key(@user.id)) })

      assert_equal 'NEW_ACCESS_TOKEN', stored.dig('credentials', 'token')
    end

    test 'clear_cache deletes cached playlists for the user' do
      log_in
      SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                              name: @song.title, position: 0)

      delete spotify_clear_playlists_cache_path

      assert_redirected_to spotify_playlists_path
      assert_equal 0, SpotifyPlaylist.for_user('test-user').count
    end

    test 'clear_cache redirects to the playlist updates when not logged in' do
      delete spotify_clear_playlists_cache_path

      assert_redirected_to spotify_playlist_updates_url
    end

    test 'refresh_counts updates follower counts for original-song playlists only' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })
      detail_stub = stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)

      post spotify_playlists_refresh_counts_path

      info = wait_for_refresh_counts

      assert_equal 'completed', info['status']
      assert_requested detail_stub
      assert_not_requested :get, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED"

      record = SpotifyPlaylist.find_by(spotify_id: 'PL_MATCHED')

      assert_equal 42, record.followers
      assert_equal 7, record.total
      assert_equal @song.code, record.original_song_code
      assert_nil SpotifyPlaylist.find_by(spotify_id: 'PL_UNMATCHED')
    end

    # position の付け方は index (fetch_playlists_from_spotify + save_playlists_to_db) と
    # 完全に一致していなければならない。ビューが order(position: :asc) で描画するため、
    # 片方だけ API 順のまま position を振ると「曲数を更新」を押した瞬間に一覧の並びが
    # 上下反転してしまう。同じ入力に対して両経路が同じ position を保存することを固定する。
    test 'refresh_counts assigns the same positions as index so the display order does not flip' do
      log_in
      OriginalSong.create!(code: 'TEST_SONG_PC_2', original_code: @original.code,
                           title: "#{@song.title}_2", track_number: 2, is_duplicate: false)
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      stub_spotify_get('playlists/PL_MATCHED_2',
                       body: playlist_detail_body(id: 'PL_MATCHED_2', name: "#{@song.title}_2",
                                                  followers: 99, total: 4))

      post spotify_playlists_refresh_counts_path

      assert_equal 'completed', wait_for_refresh_counts['status']
      # index の 'playlists are stored in reverse API order' テストと同じ期待値。
      assert_equal %w[PL_MATCHED_2 PL_MATCHED], SpotifyPlaylist.order(:position).pluck(:spotify_id)
      # 各レコードに対応する詳細レスポンスが正しく紐づいていることも確認する。
      second = SpotifyPlaylist.find_by(spotify_id: 'PL_MATCHED_2')
      first = SpotifyPlaylist.find_by(spotify_id: 'PL_MATCHED')

      assert_equal 99, second.followers
      assert_equal 4, second.total
      assert_equal 42, first.followers
      assert_equal 7, first.total
    end

    # index と同じ理由で、他人が所有する同名プレイリストに GET /playlists/{id} を
    # 発行しない（=自分のものとして扱わない）ことを固定する。
    test 'refresh_counts does not issue a request for a playlist owned by someone else' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body_with_foreign_playlist,
                                       query: { 'limit' => '50', 'offset' => '0' })
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)

      post spotify_playlists_refresh_counts_path

      assert_equal 'completed', wait_for_refresh_counts['status']
      assert_not_requested :get, "#{SpotifyApiStubs::API_BASE}/playlists/PL_FOREIGN"
      assert_nil SpotifyPlaylist.find_by(spotify_id: 'PL_FOREIGN')
    end

    test 'refresh_counts redirects to the playlist updates when not logged in' do
      post spotify_playlists_refresh_counts_path

      assert_redirected_to spotify_playlist_updates_url
      assert_not_requested :get, %r{/me/playlists}
    end

    test 'create runs the update in the background with the requesting user session' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })
      stub_spotify_put('playlists/PL_MATCHED/tracks', body: { snapshot_id: 'snap' })
      stub_playlist_items('PL_MATCHED', ['TRACK1'])

      post spotify_playlists_create_path, params: { update_type: 'windows' }

      assert_redirected_to spotify_playlists_progress_path
      assert_equal 'completed', wait_for_playlist_update['status']
      # リクエスト元のユーザーのトークンで書き込まれること（アプリトークンではない）も確認する。
      assert_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks" do |req|
        JSON.parse(req.body)['uris'] == ['spotify:track:TRACK1'] &&
          req.headers['Authorization'] == 'Bearer USER_TOKEN'
      end
    end

    # 全曲の書き込みが失敗しても run は completed で終わるため、完了カードの文言だけでは
    # 「何も書けていない」ことが伝わらない。進捗画面に失敗数が出ることを固定する。
    test 'progress reports the number of failed songs on a completed run' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })
      # 403 は SpotifyRetry がリトライしない非リトライ 4xx なので、テストがスリープしない。
      stub_spotify_put('playlists/PL_MATCHED/tracks', status: 403,
                                                      body: { error: { status: 403, message: 'Forbidden.' } })

      post spotify_playlists_create_path, params: { update_type: 'windows' }

      info = wait_for_playlist_update

      assert_equal 'completed', info['status']
      assert_equal 1, info['failed_count']
      assert_equal 'PL_MATCHED', info['failed_playlists'].first['playlist_id']

      get spotify_playlists_progress_path

      assert_response :success
      assert_match '1曲の更新に失敗しました', @response.body
      retry_path = spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_select 'form[action=?]', retry_path, count: 1
      assert_select 'form[action=?] button', retry_path, text: 'このプレイリストを再更新', count: 1
    end

    test 'progress exposes a retryable polling error target while processing' do
      log_in
      RedisPool.with do |redis|
        redis.set("playlist_update:#{@user.id}", {
          status: 'processing', update_type: 'windows', current: 0, total: 1
        }.to_json)
      end

      get spotify_playlists_progress_path

      assert_response :success
      assert_select 'link[rel="icon"][href="/icon.svg"]', count: 1
      assert_select '[data-controller="progress-polling"]'
      assert_select '[data-progress-polling-target="error"][hidden]', count: 1
      assert_select 'button[data-action="progress-polling#retry"]', text: '再試行', count: 1
    end

    test 'refresh counts turbo stream exposes a retryable polling error target' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)

      post spotify_playlists_refresh_counts_path, as: :turbo_stream

      assert_response :success
      assert_select '[data-controller="playlist-refresh-polling"]'
      assert_select '[data-playlist-refresh-polling-target="error"][hidden]', count: 1
      assert_select 'button[data-action="playlist-refresh-polling#retry"]', text: '再試行', count: 1
      assert_equal 'completed', wait_for_refresh_counts['status']
    end

    test 'create redirects to the list without touching Spotify when update_type is missing' do
      log_in

      post spotify_playlists_create_path

      assert_redirected_to spotify_playlists_path
      assert_not_requested :get, %r{/me/playlists}
      assert_nil(RedisPool.with { |r| r.get("playlist_update:#{@user.id}") })
    end

    # 未知の update_type がそのまま PlaylistUpdateService に渡ると、fetch_originals が [] を
    # 返して call が mark_completed 抜きで早期リターンし、progress_key が 'processing' のまま
    # 止まって進捗ページが永久にポーリングし続ける。Redis へ書き込む前に弾くことを固定する。
    test 'create redirects to the list without touching Spotify when update_type is unknown' do
      log_in

      post spotify_playlists_create_path, params: { update_type: 'not_a_real_type' }

      assert_redirected_to spotify_playlists_path
      assert_not_requested :get, %r{/me/playlists}
      assert_nil(RedisPool.with { |r| r.get("playlist_update:#{@user.id}") })
    end

    test 'create redirects to the playlist updates when not logged in' do
      post spotify_playlists_create_path, params: { update_type: 'windows' }

      assert_redirected_to spotify_playlist_updates_url
      assert_not_requested :get, %r{/me/playlists}
    end

    # playlists/create は副作用（バックグラウンドでのプレイリスト更新）を起こすため、
    # GET では起動できないよう POST 限定にした。誤って via: %i[get post] に戻ると
    # このテストが失敗する。
    #
    # テスト環境は config.action_dispatch.show_exceptions = :rescuable のため、
    # `get spotify_playlists_create_path` は ActionController::RoutingError を
    # 送出させず 404 レスポンスとして揉み消してしまう。ルーティング層そのものを
    # 検証するため、recognize_path を直接呼び出す。
    test 'create is not routable via GET' do
      assert_raises(ActionController::RoutingError) do
        Rails.application.routes.recognize_path(spotify_playlists_create_path, method: :get)
      end
    end

    test 'sync_single replaces playlist items with the original song tracks' do
      log_in
      create_spotify_track('TRACK1')
      playlist = SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                                         name: @song.title, total: 7, position: 0)
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      stub_spotify_put('playlists/PL_MATCHED/tracks', body: { snapshot_id: 'snap3' })
      stub_playlist_items('PL_MATCHED', ['TRACK1'])

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      # このWebMockのバージョンでは assert_requested(stub) { ... } はブロックを受け付けないため、
      # メソッド+URLの形式でリクエストボディを検証する。
      assert_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks" do |req|
        JSON.parse(req.body)['uris'] == ['spotify:track:TRACK1']
      end
      # 1曲しかないので追加の POST は起きてはならない（起きていれば二重登録になる）。
      assert_not_requested :post, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks"
      playlist.reload

      assert_equal 1, playlist.total
      assert_not_nil playlist.synced_at
    end

    test 'sync_single does not scan every page of me/playlists' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      stub_spotify_put('playlists/PL_MATCHED/tracks', body: { snapshot_id: 'snap3' })
      stub_playlist_items('PL_MATCHED', ['TRACK1'])

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_not_requested :get, %r{/me/playlists}
    end

    test 'sync_single reports that a full update is already running' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      lock = PlaylistUpdateLock.new(@user.id, ttl: 60)
      lock.acquire!

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal I18n.t('spotify.playlists.alerts.update_in_progress'), flash[:alert]
      assert_not_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks"
    ensure
      lock&.release!
    end

    test 'sync_single refuses a playlist whose name is not an original song' do
      log_in

      post spotify_playlist_sync_path(id: 'PL_UNMATCHED', name: '原曲名ではないプレイリスト')

      assert_redirected_to spotify_playlists_path
      assert_equal '原曲が見つかりません: 原曲名ではないプレイリスト', flash[:alert]
      # 原曲名でない時点で弾かれるため、Spotify への問い合わせ自体が起きない。
      assert_not_requested :get, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED"
      assert_not_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED/tracks"
      assert_not_requested :post, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED/tracks"
    end

    test 'sync_single refuses when the id does not belong to the user' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('playlists/PL_SOMEONE_ELSE', status: 404,
                                                    body: { error: { status: 404, message: 'Not found.' } })

      post spotify_playlist_sync_path(id: 'PL_SOMEONE_ELSE', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal "プレイリストが見つかりません: #{@song.title}", flash[:alert]
      assert_not_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_SOMEONE_ELSE/tracks"
      assert_not_requested :post, "#{SpotifyApiStubs::API_BASE}/playlists/PL_SOMEONE_ELSE/tracks"
    end

    test 'sync_single refuses when the id maps to a different playlist name' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('playlists/PL_UNMATCHED',
                       body: playlist_detail_body(id: 'PL_UNMATCHED', name: '原曲名ではないプレイリスト'))

      post spotify_playlist_sync_path(id: 'PL_UNMATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal "プレイリストが見つかりません: #{@song.title}", flash[:alert]
      assert_not_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED/tracks"
      assert_not_requested :post, "#{SpotifyApiStubs::API_BASE}/playlists/PL_UNMATCHED/tracks"
    end

    # GET /me/playlists にはフォロー中・共同編集のプレイリストも含まれるため、
    # 「一覧に出る」ことは「自分が所有している」ことの証明にならない。原曲名と同名の
    # 他人のプレイリストを差し替えてしまわないことを固定する。
    test 'sync_single refuses a playlist owned by someone else' do
      log_in
      create_spotify_track('TRACK1')
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body(owner_id: 'someone-else'))

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal "プレイリストが見つかりません: #{@song.title}", flash[:alert]
      # 名前は一致しているので、拒否の理由は所有者不一致以外にありえない。
      assert_requested :get, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED"
      assert_not_requested :put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks"
      assert_not_requested :post, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks"
    end

    # PUT 済みの先頭100件だけが反映された「途中まで書けた」状態を、
    # synced_at を落として記録する（PUT は冪等なので再同期で完全に復旧できる）。
    test 'sync_single clears synced_at when a later batch write fails' do
      log_in
      101.times { |i| create_spotify_track(format('TRACK%03d', i)) }
      playlist = SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                                         name: @song.title, total: 7, synced_at: 1.day.ago, position: 0)
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      stub_spotify_put('playlists/PL_MATCHED/tracks', body: { snapshot_id: 'snap' })
      # 403 は SpotifyRetry がリトライしない非リトライ 4xx なので、テストがスリープしない。
      stub_spotify_post('playlists/PL_MATCHED/tracks', status: 403,
                                                       body: { error: { status: 403, message: 'Forbidden.' } })

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal I18n.t('spotify.playlists.alerts.sync_failed'), flash[:alert]
      assert_nil playlist.reload.synced_at
    end

    test 'sync_single reports a rate limit without leaking the raw error message' do
      log_in
      create_spotify_track('TRACK1')
      playlist = SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                                         name: @song.title, total: 7, synced_at: 1.day.ago, position: 0)
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      # 120秒は対話的な上限(max_retry_after: 60)は超えるが、デフォルト(900)は下回る値。
      # これにより、呼び出し側が max_retry_after: 60 を渡し忘れて既定値にフォールバックした
      # 場合は実際に120秒スリープするため、このテストが確実に検知できる
      # （3600のように両方の上限を超える値だと、渡し忘れても同じく即時例外になり検知できない）。
      stub_spotify_rate_limited(:put, 'playlists/PL_MATCHED/tracks', retry_after: 120)

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal I18n.t('spotify.playlists.alerts.rate_limited'), flash[:alert]
      assert_nil playlist.reload.synced_at
    end

    test 'sync_single reports a quota exhaustion separately from a plain rate limit' do
      log_in
      create_spotify_track('TRACK1')
      playlist = SpotifyPlaylist.create!(spotify_id: 'PL_MATCHED', spotify_user_id: 'test-user',
                                         name: @song.title, total: 7, synced_at: 1.day.ago, position: 0)
      stub_spotify_get('playlists/PL_MATCHED', body: playlist_detail_body)
      stub_request(:put, "#{SpotifyApiStubs::API_BASE}/playlists/PL_MATCHED/tracks")
        .to_return(status: 429,
                   body: { error: { status: 429, reason: 'QUOTA_EXCEEDED', message: 'quota' } }.to_json,
                   headers: { 'Content-Type' => 'application/json', 'Retry-After' => '7200' })

      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlists_path
      assert_equal I18n.t('spotify.playlists.alerts.quota_exceeded'), flash[:alert]
      assert_nil playlist.reload.synced_at
    end

    test 'original_songs exports playlist urls for matched original songs' do
      log_in
      stub_spotify_get('me/playlists', body: me_playlists_body,
                                       query: { 'limit' => '50', 'offset' => '0' })

      get spotify_playlists_original_songs_path

      assert_response :success
      data = response.parsed_body
      songs = data.values.flatten.flat_map { |o| o['original_songs'] }

      assert_includes songs.map { |s| s['name'] }, @song.title
      assert_includes songs.map { |s| s['playlist_url'] },
                      'https://open.spotify.com/playlist/PL_MATCHED'
      assert_not_includes songs.map { |s| s['name'] }, '原曲名ではないプレイリスト'
    end

    # 復旧まで数時間かかるクォータ超過を、しばらく待てば済む制限やほかの失敗に埋もれさせない。
    # どれも Spotify から読むだけなので、プレイリストを書き換える同期のやり直しは促さない。
    test 'original_songs reports a quota exhaustion separately from a plain rate limit' do
      log_in
      stub_request(:get, "#{SpotifyApiStubs::API_BASE}/me/playlists")
        .with(query: { 'limit' => '50', 'offset' => '0' })
        .to_return(status: 429,
                   body: { error: { status: 429, reason: 'QUOTA_EXCEEDED', message: 'quota' } }.to_json,
                   headers: { 'Content-Type' => 'application/json', 'Retry-After' => '7200' })

      get spotify_playlists_original_songs_path

      assert_redirected_to spotify_playlist_updates_path
      assert_equal 'Spotify の利用枠を使い切ったため、JSONを保存できませんでした。復旧まで数時間かかることがあります。', flash[:alert]
    end

    test 'original_songs asks to save again later after a plain rate limit' do
      log_in
      stub_request(:get, "#{SpotifyApiStubs::API_BASE}/me/playlists")
        .with(query: { 'limit' => '50', 'offset' => '0' })
        .to_return(status: 429, body: '{}',
                   headers: { 'Content-Type' => 'application/json', 'Retry-After' => '3600' })

      get spotify_playlists_original_songs_path

      assert_redirected_to spotify_playlist_updates_path
      assert_equal 'Spotify の制限中のため、JSONを保存できませんでした。しばらく待って、もう一度保存してください。', flash[:alert]
    end

    test 'original_songs does not show the raw error' do
      log_in
      stub_request(:get, "#{SpotifyApiStubs::API_BASE}/me/playlists")
        .with(query: { 'limit' => '50', 'offset' => '0' })
        .to_raise(StandardError.new('raw error'))

      get spotify_playlists_original_songs_path

      assert_redirected_to spotify_playlist_updates_path
      assert_equal 'JSONを保存できませんでした。もう一度保存してください。繰り返すときは、ログアウトしてログインし直してください。', flash[:alert]
    end

    test 'original_songs redirects to the playlist updates when not logged in' do
      get spotify_playlists_original_songs_path

      assert_redirected_to spotify_playlist_updates_url
    end

    # sync_single は実際のプレイリストを書き換える唯一のエンドポイント。before_action の
    # only: リストから外れても他の認証テストは全部緑のままになり、その結果生じる
    # NoMethodError も末尾の rescue StandardError に飲まれて「同期エラー」に化けるため、
    # このアクション専用の未ログインテストを固定しておく。
    test 'sync_single redirects to the playlist updates when not logged in' do
      post spotify_playlist_sync_path(id: 'PL_MATCHED', name: @song.title)

      assert_redirected_to spotify_playlist_updates_url
    end
  end
end
