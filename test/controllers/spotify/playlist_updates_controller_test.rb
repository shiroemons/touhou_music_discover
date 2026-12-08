# frozen_string_literal: true

require 'test_helper'

module Spotify
  class PlaylistUpdatesControllerTest < ActionDispatch::IntegrationTest
    include SpotifyPlaylistUpdates

    # 画面を作り直しても送り先が変わらないことを確かめるため、ルートのヘルパーを使わずに書く。
    LOGIN = 'post /auth/spotify'
    LOGOUT = 'delete /logout'
    UPDATES = [
      'post /spotify/playlists/create?update_type=windows',
      'post /spotify/playlists/create?update_type=pc98',
      'post /spotify/playlists/create?update_type=zuns_music_collection',
      'post /spotify/playlists/create?update_type=akyus_untouched_score',
      'post /spotify/playlists/create?update_type=commercial_books'
    ].freeze

    test 'offers only the login when signed out' do
      get spotify_playlist_updates_path

      assert_page forms: [LOGIN], primary: ['Spotifyでログイン'], links: []
      assert_select 'h2', text: 'Spotify へのログインが必要です'
      assert_select 'form[action="/auth/spotify"] button[data-turbo="false"]'
    end

    test 'does not look signed in when the Spotify connection has expired' do
      RedisPool.with { |redis| redis.del(auth_key) }

      visit_signed_in

      assert_page forms: [LOGOUT, LOGIN], primary: ['Spotifyでログインし直す'], links: []
      assert_select 'h2', text: 'Spotify との接続が切れています'
      assert_select '.adm-account', count: 0
    end

    test 'offers nothing to update when Redis is unreachable' do
      log_in
      with_unreachable_playlist_redis { get spotify_playlist_updates_path }

      assert_page forms: [], primary: [], links: %w[/spotify/playlist_updates]
      assert_select 'h2', text: '更新の状態を読み込めません'
    end

    test 'offers the five updates, the list and the JSON when connected' do
      visit_signed_in

      assert_page forms: [LOGOUT, *UPDATES], primary: []
      assert_select '.adm-account', text: 'Playlist User でログイン中'
      assert_select 'section.adm-alert', count: 0
      assert_select '.adm-note', text: '原曲ごとのプレイリストの中身を、登録済みの曲に入れ替えます。'
    end

    test 'lists the fetched playlists with their track counts, each opening in Spotify' do
      add_playlist(url: 'https://open.spotify.com/playlist/PL1', total: 1234)

      %i[ja en].each do |locale|
        I18n.with_locale(locale) { visit_signed_in }

        assert_no_missing_translations
        assert_select '.adm-pls h4', text: 'テスト作品'
        assert_select '.adm-pls li', text: /一覧の原曲\s*1,234/
        assert_select '.adm-pls li a[href=?][target=_blank][rel=noopener]', 'https://open.spotify.com/playlist/PL1'
      end
    end

    test 'has no playlist panel before the first fetch' do
      visit_signed_in

      assert_select '.adm-pls', count: 0
    end

    test 'keeps working when the user row is gone but the Spotify login remains' do
      log_in
      @user.delete
      get spotify_playlist_updates_path

      assert_page forms: [LOGOUT, *UPDATES], primary: []
      assert_select '.adm-account', text: 'Spotifyユーザー でログイン中'
    end

    test 'never starts an update without the confirmation' do
      visit_signed_in

      assert_select 'form[action*="playlists/create"] button:not([type=button])', count: 0
      assert_select 'form[action*="playlists/create"][data-controller="admin-action-confirm"]', count: 5
      assert_select 'form[action$="windows"] dialog[aria-labelledby="update-confirm-windows"]' do
        assert_select 'h2#update-confirm-windows', text: 'Windowsシリーズを更新しますか？'
        assert_select 'li', count: 2
        assert_select 'li', text: '手で足した曲は消えます。'
      end
    end

    test 'shows when the last update completed in Japan time' do
      travel_to Time.utc(2026, 12, 8) do
        store_update(status: 'completed', current: 426, failed_count: 0, completed_at: '2026-12-07 15:30:00 UTC')
        visit_signed_in
      end

      assert_page forms: [LOGOUT, *UPDATES], primary: []
      assert_equal ['12/8 00:30 に完了', '', '', '', ''], records
      assert_select '.adm-note', text: /日時が出るのは、最後に更新した種別だけです。/
    end

    test 'adds the year to a record from another year' do
      travel_to Time.utc(2027, 1, 10) do
        store_update(status: 'completed', completed_at: '2026-12-07 15:30:00 UTC')
        visit_signed_in
      end

      assert_equal '2026/12/8 00:30 に完了', records.first
    end

    test 'leads to the progress and hides the updates while one is running' do
      store_update(locked: true)
      visit_signed_in

      assert_page forms: [LOGOUT], primary: ['進み具合を見る'], links: %w[/spotify/playlists/progress /spotify/playlists /spotify/playlists/original_songs]
      assert_select '.adm-alert--info h2', text: 'Windowsシリーズを更新中'
      assert_select '.adm-alert--info p', text: /原曲 426 のうち 120 まで/
      assert_select '[role=progressbar][aria-valuenow="28"]'
      assert_select '.adm-note', text: /終わるまで、ほかの種別は更新できません。/
    end

    test 'says preparing until the number of songs is known' do
      store_update(locked: true, current: 0, total: 0)
      visit_signed_in

      assert_select '.adm-alert--info p', text: /\A準備中/
      assert_select '[role=progressbar].is-indeterminate:not([aria-valuenow])'
    end

    test 'offers to start over the type that failed' do
      store_update(status: 'error')
      visit_signed_in

      assert_page forms: [LOGOUT, *UPDATES], primary: ['やり直す'], links: %w[/spotify/playlists/progress /spotify/playlists /spotify/playlists/original_songs]
      assert_select '.adm-alert--crit h2', text: 'Windowsシリーズの更新が途中で止まりました'
      assert_select 'form[action$="windows"] > .adm-btn--primary', text: 'やり直す'
      assert_select 'form[action$="pc98"] li', text: '始めると、前回（Windowsシリーズ）の結果は見られなくなります。'
    end

    # 進捗の画面はロックを見ないため、終わりの記録がないとずっと「更新中」に見える。
    test 'does not lead to the progress of an interrupted update' do
      store_update(update_type: 'pc98')
      visit_signed_in

      assert_page forms: [LOGOUT, *UPDATES], primary: ['やり直す']
      assert_select '.adm-alert--warn h2', text: 'PC-98シリーズの更新が終わったか確認できません'
    end

    test 'leads to the failed playlists without asking to start over' do
      store_update(status: 'completed', failed_count: 12, completed_at: '2026-12-07 15:30:00 UTC')
      visit_signed_in

      assert_page forms: [LOGOUT, *UPDATES], primary: [], links: %w[/spotify/playlists/progress /spotify/playlists /spotify/playlists/original_songs]
      assert_select '.adm-alert--warn h2', text: '最後の更新で 12件 失敗しました'
      assert_select '.adm-alert--warn a', text: '失敗した12件を見る'
    end

    test 'does not push starting over while Spotify is limiting requests' do
      SpotifyRateLimit.cache_store = ActiveSupport::Cache::MemoryStore.new
      SpotifyRateLimit.record!(retry_after: 3600)
      store_update(status: 'error')
      visit_signed_in

      assert_page forms: [LOGOUT, *UPDATES], primary: [], links: %w[/spotify/playlists/progress /spotify/playlists /spotify/playlists/original_songs]
      assert_select '.adm-banner', count: 1
      assert_select '.adm-alert--crit p', text: '制限が終わってから「やり直す」を押すと、最初から更新します。'
      assert_select '.adm-alert--crit p', text: /ログインし直して/, count: 0
      assert_select 'dialog li', text: 'Spotify の制限中です。いま始めると、失敗することがあります。', count: 5
    ensure
      SpotifyRateLimit.cache_store = nil
    end

    test 'shows why the JSON could not be saved' do
      store_auth(expires_at: 1.hour.from_now)
      stub_request(:get, "#{SpotifyApiStubs::API_BASE}/me/playlists").with(query: hash_including({}))
                                                                     .to_return(status: 429, body: '{}', headers: { 'Retry-After' => '3600' })
      log_in
      get '/spotify/playlists/original_songs'
      message = flash[:alert]
      follow_redirect!

      assert_predicate message, :present?
      assert_select '.adm-alert--crit[role=alert]', text: message
    end

    # 一覧と進捗は flash を表示しないので、更新が終わってからこの画面に出ることがある。
    test 'drops the leftover message about an update in progress' do
      store_update(locked: true)
      log_in
      post '/spotify/playlists/create?update_type=pc98'

      assert_equal I18n.t('spotify.playlists.alerts.update_in_progress'), flash[:alert]

      store_update(status: 'completed', completed_at: '2026-12-07 15:30:00 UTC')
      get spotify_playlist_updates_path

      assert_select '[role=alert]', count: 0
    end

    test 'leads back to the admin' do
      get spotify_playlist_updates_path

      assert_equal [admin_root_path] * 2, css_select('.adm-top--single a').pluck('href')
      assert_select '.adm-top--single a[data-turbo-prefetch="false"]', count: 2
    end

    test 'shows the same site name on every layout' do
      titles = [spotify_playlist_updates_path, admin_root_path, '/albums'].map do |path|
        get path
        css_select('head title').text
      end

      assert_equal ['プレイリスト更新 - 東方同人音楽流通管理', 'ホーム - 東方同人音楽流通管理', '東方同人音楽流通管理'], titles

      [spotify_playlist_updates_path, admin_root_path].each do |path|
        get path

        assert_select '.adm-brand span', text: '東方同人音楽流通管理', count: 1
      end
    end

    # 違うタグがあると、管理画面と行き来するたびに Turbo が画面全体を読み込み直す。
    test 'tracks the same assets as the admin' do
      updates, admin = [spotify_playlist_updates_path, admin_root_path].map do |path|
        get path
        css_select('[data-turbo-track]').map(&:to_s)
      end

      assert_equal 2, updates.size
      assert_equal admin, updates
    end

    test 'offers the same width switch as the admin once signed in' do
      get spotify_playlist_updates_path

      assert_select '.adm-page-width', count: 0

      visit_signed_in

      assert_select '.adm-top .adm-page-width button', count: 2
    end

    test 'is never restored from a cache' do
      visit_signed_in

      assert_equal 'no-store', response.headers['Cache-Control']
      assert_select 'meta[name="turbo-cache-control"][content="no-cache"]'
      assert_select 'body[data-controller="reload-on-restore"]'
    end

    test 'renders every state in English' do
      [{ locked: true }, { status: 'error' }, {}, { status: 'completed', failed_count: 1, completed_at: '2026-12-07 15:30:00 UTC' }].each do |attributes|
        store_update(**attributes)
        I18n.with_locale(:en) { visit_signed_in }

        assert_select 'h1', text: 'Update playlists'
        assert_no_missing_translations
      end
    end

    private

    def log_in = post('/test_login', params: { user_id: @user.id })

    def visit_signed_in
      log_in
      get spotify_playlist_updates_path
    end

    def add_playlist(url:, total:)
      original = Original.create!(code: 'TEST_PLU', title: 'テスト作品', short_title: 'テスト作品', original_type: :windows, series_order: 9990)
      original_song = OriginalSong.create!(code: 'TEST_PLU-1', original:, title: '一覧の原曲', track_number: 1, is_duplicate: false)
      SpotifyPlaylist.create!(spotify_id: 'PL1', name: original_song.title, spotify_url: url, total:, spotify_user_id: 'playlist-user', original_song:)
    end

    def assert_page(forms:, primary:, links: %w[/spotify/playlists /spotify/playlists/original_songs])
      assert_response :success
      assert_equal forms, page_forms
      assert_equal primary, page_primary_buttons
      # Spotify に取りに行くことがあるリンクは、マウスを乗せただけで始まる Turbo の先読みを止める
      assert_equal links, css_select('a[href^="/spotify"]').pluck('href')
      assert_equal links, css_select('a[href^="/spotify"][data-turbo="false"]').pluck('href')
      assert_equal 1, response.body.scan('<html').size
      assert_select 'link[rel="icon"]', count: 1
      assert_no_missing_translations
    end

    def page_forms
      css_select('form').map { |form| "#{form.at_css('input[name=_method]')&.[]('value') || form['method']} #{form['action']}" }
    end

    def page_primary_buttons
      css_select('.adm-btn--primary').reject { it.ancestors('dialog').any? }.map { it.text.strip }
    end

    def records = css_select('.adm-upd-record').map { it.text.strip }

    def assert_no_missing_translations
      assert_no_match(/translation[ _]missing/i, response.body)
    end
  end
end
