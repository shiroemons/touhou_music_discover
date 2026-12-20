# frozen_string_literal: true

require 'test_helper'

module Admin
  class DashboardControllerTest < ActionDispatch::IntegrationTest
    include AdminHomeScenarios

    test 'shows the home without legacy admin links' do
      get admin_root_url

      assert_response :success
      assert_select 'h1', 'ホーム'
      assert_select 'link[rel=?][type=?][href=?]', 'icon', 'image/svg+xml', '/icon.svg'
      assert_select 'a[href=?]', '/avo', count: 0
      assert_select '.admin-toast-item', count: 0
      assert_select 'button[data-admin-theme-mode=?][aria-label=?]', 'dark', '暗いテーマ'
    end

    test 'guides an empty catalog to the first import' do
      get admin_root_url

      assert_home_step 'take_in', 'now', 'まだ取り込みがありません', primary: '新譜を取り込む'
      assert_select '.adm-steps-primary a[href=?]', admin_resource_action_path('albums', 'bulk_retrieval')
      assert_select '.adm-wave .adm-empty'
      assert_select '.adm-releases .adm-empty'
      assert_select '.adm-cov .adm-empty'
    end

    # 件数の数え方と一覧の絞り込みのどちらを変えても、ここで食い違いに気づけるようにする。
    test 'leads every number to a list with the same count' do
      register_albums_for_every_number

      get admin_root_url
      numbers = css_select('main a[data-home-count]').map { |link| [link['href'], link['data-home-count'].to_i] }.uniq
      other_numbers = css_select('main a:not([data-home-count]):not(.adm-next-item):not(.adm-next-more)').map(&:text).grep(/\d\s*[枚曲件]/)
      more = css_select('a.adm-next-more').sole

      assert_empty other_numbers
      assert_equal expected_number_paths.sort, numbers.map(&:first).sort
      assert_equal css_select('.adm-next a.adm-next-item').size + more['data-home-more'].to_i,
                   numbers.to_h.fetch(albums_path(tracks_original_songs: 'missing'))
      numbers.each do |href, count|
        get href

        assert_predicate count, :positive?, href
        assert_equal count, css_select('[data-admin-total-count]').sole['data-admin-total-count'].to_i, href
      end
    end

    test 'asks for circles and release dates right after an import' do
      register_album('9799000000010', circle: nil, dated: false, services: %i[spotify apple_music ytmusic])

      get admin_root_url

      assert_home_step 'complete', 'now', '要対応 · サークル未設定 1枚 · 配信日を調べていない 1枚', primary: 'サークルを選ぶ'
      assert_select 'details[data-step=complete] a.adm-btn:not(.adm-btn--primary)', '配信日を取得'
      assert_select 'details[data-step=complete] li', /LINE MUSIC にない 1枚\s*今すぐ探す/
      assert_select 'details[data-step=originals][data-state=later] .adm-step-st', '要対応 · 1曲 / 1枚'
    end

    test 'leads to the next album with its jacket' do
      register_album('9799000000010', tracks: 2)
      register_album('9799000000020', tracks: 3, name: 'Next Album', circle: 'Next Circle')

      get admin_root_url

      assert_home_step 'originals', 'now', '要対応 · 5曲 / 2枚', primary: '原曲を付ける'
      assert_select '.adm-steps-primary a[href=?]', admin_track_original_song_assignments_path(album: '9799000000020')
      assert_select '.adm-next a.adm-next-item', count: 2
      assert_select '.adm-next a.adm-next-item.is-first[href=?]', admin_track_original_song_assignments_path(album: '9799000000020') do
        assert_select 'strong', 'Next Album'
        assert_select 'small', 'Next Circle'
        assert_select 'small', '未設定 3曲'
      end
      assert_select 'a.adm-next-more', count: 0
    end

    test 'lists the remaining albums with what each of them needs' do
      register_album('9799000000030', tracks: 3, name: 'Next Album', circle: 'Next Circle')
      register_finished_album('9799000000020', name: 'Partly Delivered', services: %i[spotify apple_music])
      register_finished_album('9799000000010')

      get admin_root_url

      cards = css_select('.adm-remaining a.adm-next-item').map { |card| [card['href'], card.at_css('strong').text, card.css('small').map(&:text)] }

      assert_equal [
        [admin_track_original_song_assignments_path(album: '9799000000030'), 'Next Album', ['Next Circle', '未設定 3曲']],
        [admin_resource_path('albums', Album.find_by!(jan_code: '9799000000020')), 'Partly Delivered', ['Circle 9799000000020', 'YouTube Music・LINE MUSIC にない']]
      ], cards
      assert_select '.adm-remaining[data-turbo-prefetch=false] a[data-home-count="1"]', text: '原曲を付ける 1枚'
    end

    test 'has no wall of albums when nothing remains' do
      register_finished_album('9799000000010')

      get admin_root_url

      assert_select '.adm-remaining', count: 0
    end

    test 'keeps new albums out of the next ones while an import runs' do
      register_album('9799000000010', registered_at: 2.days.ago)
      register_album('9799000000020', registered_at: 5.minutes.ago)
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)
      ActionRun.update!(run, current: 3, total: 7, step_progress: { current: 25, total: 50 }, message: 'YouTube Music トラックを取得しています')

      while_running(run) { get admin_root_url }

      assert_home_step 'originals', 'now', '要対応 · 2曲 / 2枚', primary: '原曲を付ける'
      assert_select 'details[data-step=take_in][data-state=running] .adm-step-st', '実行中 · 工程 4 / 7'
      assert_select 'details[data-step=complete][data-state=running] .adm-step-st', '実行中 · 工程 4 / 7'
      assert_select 'details[data-step=take_in] .adm-run', %r{25 / 50}
      assert_select 'details[data-step=take_in] .adm-run i[style="inline-size: 50%"]'
      assert_select 'details[data-step=take_in]', /YouTube Music トラックを取得しています/
      assert_select '.adm-next a.adm-next-item', count: 1
      assert_select '.adm-lead', '取り込み中のアルバムは、終わってから付けます。'
    end

    test 'shows the progress when a running import leaves nothing else to do' do
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)
      register_album('9799000000010', registered_at: 5.minutes.ago)

      while_running(run) { get admin_root_url }

      assert_home_step 'take_in', 'running', '実行中', primary: '進捗を見る'
      assert_select 'details[data-step=originals][data-state=later] .adm-step-st', '取り込みが終わってから · 1枚'
      assert_select '.adm-next a.adm-next-item', count: 0
    end

    test 'shows why the last import stopped and how to continue' do
      register_album('9799000000010')
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)
      ActionRun.fail!(run, StandardError.new('<b>connection lost</b>'))

      get admin_root_url

      assert_home_step 'take_in', 'fail', '失敗', primary: '続きを取り込む'
      assert_select 'details[data-step=take_in] .adm-step-error', '<b>connection lost</b>'
      assert_select 'details[data-step=take_in] a', '止まった処理を見る'
    end

    test 'offers the automatic matches with a way around them' do
      register_auto_assignable_albums

      get admin_root_url

      assert_home_step 'originals', 'now', '要対応 · 1曲 / 1枚', primary: '自動の候補を確認する'
      assert_select '.adm-steps-primary a[href=?]', admin_resource_action_path('tracks', 'auto_assign_original_songs')
      assert_select '.adm-steps-primary a.adm-btn--link[href=?]', admin_track_original_song_assignments_path(album: '9794000000020'),
                    text: '使わずに1枚ずつ付ける'
      assert_select '.adm-lead', 'そのうち 1曲は自動で付けられます。'
    end

    test 'hands over the export command and records when it was shown' do
      register_finished_album('9799000000010')

      get admin_root_url

      assert_home_step 'publish', 'now', '要対応 · 出力待ち 1枚', primary: '出力コマンドをコピー'
      assert_select '.adm-steps-primary button[data-controller=admin-clipboard][data-admin-clipboard-text-value=?]',
                    'JAN_CODES=9799000000010 devbox run export:for_algolia'
      checked_at = css_select('.adm-steps-primary form input[name=checked_at]').sole['value']
      register_finished_album('9799000000020')
      post admin_algolia_export_url, params: { checked_at: }

      assert_redirected_to admin_root_path
      follow_redirect!

      assert_select '.admin-toast-item', /出力済みにしました。/
      assert_home_step 'publish', 'now', '要対応 · 出力待ち 1枚', primary: '出力コマンドをコピー'
      assert_select 'code', 'JAN_CODES=9799000000020 devbox run export:for_algolia'
    end

    test 'does not record an export without a valid time' do
      ['', 'yesterday', 1.day.from_now.iso8601].each do |checked_at|
        post admin_algolia_export_url, params: { checked_at: }

        assert_includes [302, 400], response.status
        assert_nil AlgoliaExport.new.recorded_at
      end
    end

    test 'tells that the export could not be recorded while Redis is unreachable' do
      with_unreachable_redis { post admin_algolia_export_url, params: { checked_at: 1.minute.ago.iso8601(6) } }

      assert_redirected_to admin_root_path
      assert_match(/Redis につながらず/, flash[:alert])
    end

    test 'returns to the next import when everything is done' do
      register_finished_album('9799000000010', registered_at: Time.current.beginning_of_day - 68.days)
      travel_to(Time.utc(2100, 12, 10, 3)) { AlgoliaExport.new.record!(at: Time.current) }
      recorded_on = Time.utc(2100, 12, 10)

      travel_to(recorded_on + 1.day) { get admin_root_url }

      assert_home_step 'take_in', 'now', /\A前回の取り込み /, primary: '新譜を取り込む'
      assert_select 'details[data-state=done]', count: 3
      assert_select 'details[data-step=publish] .adm-step-st', '出力済み（12/10 に記録）'
      assert_select '.adm-next', count: 0
      assert_select '.adm-cov-rows', count: 0
      assert_select '[aria-label=急がない確認]', count: 0
    end

    test 'shows when the next release is expected' do
      release_dates = (0..4).map { Date.new(2026, 1, 1) + (it * 90) }
      release_dates.each_with_index { |date, index| register_release(date, "97990001#{index}") }

      {
        10 => ['追加配信の予測 3/27 ごろ', '予測 · あと80日'],
        90 => %w[追加配信の予測時期です そろそろの時期],
        91 => %w[追加配信の予測時期を過ぎました 予測より遅れ]
      }.each do |days, (status, timing)|
        travel_to(release_dates.last.in_time_zone('Asia/Tokyo') + days.days + 12.hours) { get admin_root_url }

        assert_select 'details[data-step=take_in] .adm-step-st span', text: status
        assert_select '.adm-wave [data-forecast]', count: 0
        assert_select '.adm-releases [data-forecast=?]', '2027-03-27' do
          assert_select 'strong', text: '2027/3/27 ごろ'
          assert_select 'small', text: timing
          assert_select 'p', /配信間隔の中央値 90日/
        end
        assert_select '.adm-release-bars [data-major=true]', count: 5
        assert_select 'details[data-step=take_in] p', %r{早ければ 3/27、遅ければ 3/27}
      end
    end

    test '配信日別グラフでは登録日が違う作品も配信日でまとめ、未確定分を分ける' do
      date = Date.new(2025, 1, 10)
      register_album('9799000000010', registered_at: 5.days.ago).ytmusic_album.update!(distributed_on: date)
      register_album('9799000000020', registered_at: 2.days.ago).ytmusic_album.update!(distributed_on: date)
      register_album('9799000000030', dated: false)

      get admin_root_url

      assert_select '.adm-release-bars li', count: 1
      assert_select '.adm-release-bars [data-release-date="2025-01-10"] b', '2'
      assert_select '.adm-releases small', '配信日未確定 1枚'
      assert_select '.adm-release-outlook p', /あと5回分/
    end

    test 'does not guess the next release from a few of them' do
      register_finished_album('9799000000010')

      get admin_root_url

      assert_response :success
      assert_select '[data-forecast]', count: 0
      assert_select 'details[data-step=take_in] .adm-step-st', text: /予測/, count: 0
    end

    test 'links the top bar to the running action on every page' do
      run = start_action_run('albums', 'bulk_retrieval')

      while_running(run) { get admin_resources_url('circles') }

      assert_select '.adm-top a.adm-pill[href=?]', admin_resource_action_run_path('albums', 'bulk_retrieval', run), text: '実行中 1件'
    end

    test 'lists the running actions in the top bar when there are several' do
      runs = [start_action_run('albums', 'bulk_retrieval'), start_action_run('tracks', 'auto_assign_original_songs')]

      while_running(*runs) { get admin_root_url }

      assert_select '.adm-top details.adm-menu summary.adm-pill', '実行中 2件'
      assert_select '.adm-top-status-slot .adm-menu-list a', count: 2
    end

    test 'leaves the run being watched out of the top bar' do
      run = start_action_run('albums', 'bulk_retrieval')

      while_running(run) { get admin_resource_action_run_url('albums', 'bulk_retrieval', run) }

      assert_response :success
      assert_select '.adm-top-status-slot', count: 0
    end

    test 'hides the top bar status while nothing runs' do
      get admin_root_url

      assert_select '.adm-top-status-slot', count: 0
    end

    test 'shows Spotify rate limit countdown when Retry-After is recorded' do
      cache = ActiveSupport::Cache::MemoryStore.new
      observed_at = Time.current.change(usec: 0)
      expires_at = observed_at + 3267.seconds

      with_spotify_rate_limit_cache(cache) do
        SpotifyRateLimit.record!(retry_after: 3267, source: 'test', observed_at:)

        travel_to observed_at + 10.seconds do
          get admin_root_url
        end

        assert_response :success
        assert_select '.admin-rate-limit-banner[data-controller=?]', 'countdown'
        assert_select '.admin-rate-limit-banner[data-countdown-expires-at-value=?]', expires_at.to_i.to_s
        assert_select '.admin-rate-limit-kicker', 'Spotify API 429'
        assert_select '.admin-rate-limit-body strong', 'Spotify APIのレート制限中'
        assert_select '[data-countdown-target=?]', 'seconds', '54分17秒'
        assert_select '.admin-rate-limit-schedule', /再開予定: .+（日本時間）/
        assert_select '.admin-rate-limit-meta', /検出: .+（日本時間）/
      end
    end

    private

    # 開いている段・丸の形・状態の文・主ボタンの4つがそろって、次にやることが伝わる。
    def assert_home_step(key, state, status, primary:)
      assert_response :success
      assert_select 'details.adm-step[name=steps]', count: 4
      assert_select 'details.adm-step[open]', count: 1
      assert_select "details.adm-step[open][data-step=#{key}][data-state=#{state}] .adm-step-st", status
      assert_select 'main .adm-btn--primary', count: 1
      assert_select '.adm-steps-primary > .adm-btn--primary', primary
      assert_select 'main .adm-btn--danger', count: 0
    end

    def register_albums_for_every_number
      @older_wave = 40.days.ago
      @latest_wave = 5.days.ago
      register_finished_album('9799000000010', registered_at: @older_wave, circle: nil, assigned_at: 35.days.ago)
      register_finished_album('9799000000020', registered_at: @older_wave, services: %i[ytmusic line_music], assigned_at: 35.days.ago)
      register_album('9799000000030', registered_at: @older_wave, services: %i[spotify apple_music])
      YtmusicAlbum.find_by!(album: Album.find_by!(jan_code: '9799000000010')).update!(total_tracks: 2)
      LineMusicAlbumReplacementCandidate.create!(
        line_music_album: LineMusicAlbum.unscoped.find_by!(album: Album.find_by!(jan_code: '9799000000010')),
        line_music_id: 'replacement', name: 'Replacement'
      )
      register_album('9799000000040', registered_at: @latest_wave, circle: nil, tracks: 2)
      register_album('9799000000050', registered_at: @latest_wave, services: %i[spotify apple_music ytmusic])
      6.times { |index| register_album("979900000006#{index}", registered_at: @latest_wave) }
      register_finished_album('9799000000070', registered_at: @latest_wave, title: 'オリジナル').update!(is_touhou: false)
    end

    def expected_number_paths
      older, latest = [@older_wave, @latest_wave].map { |time| time.in_time_zone('Asia/Tokyo').to_date.iso8601 }
      [
        albums_path, albums_path(touhou: 'true'), *%w[tracks circles original_songs].map { |key| admin_resources_path(key) },
        *%w[any spotify apple_music ytmusic line_music].map { |service| albums_path(not_delivered: service) },
        *[older, latest].flat_map { |wave| [albums_path(wave:), albums_path(wave:, tracks_original_songs: 'missing')] },
        albums_path(wave: latest, not_delivered: 'any'), albums_path(wave: latest, not_delivered: 'line_music'),
        albums_path(wave: latest, circle_status: 'missing', touhou: 'true'), albums_path(circle_status: 'missing', touhou: 'true'),
        albums_path(tracks_original_songs: 'missing'), admin_resources_path('tracks', filters: { original_songs_count: 'none' }),
        admin_resources_path('ytmusic_albums', filters: { track_status: 'incomplete' }),
        admin_resources_path('line_music_albums', filters: { replacement: 'available' })
      ]
    end

    def albums_path(**filters) = admin_resources_path('albums', filters: filters.presence)

    def with_spotify_rate_limit_cache(cache)
      SpotifyRateLimit.cache_store = cache
      yield
    ensure
      SpotifyRateLimit.cache_store = nil
    end
  end
end
