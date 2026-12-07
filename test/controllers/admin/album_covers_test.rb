# frozen_string_literal: true

require 'test_helper'

module Admin
  class AlbumCoversTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    SPOTIFY_IMAGES = { images: [640, 300, 64].map { { url: "https://images.example/#{it}.jpg", width: it } } }.freeze

    test 'lines up albums by their jacket and leaves only what needs work on the card' do
      album = create_catalog_album('9794000000010', tracks: 2, services: %i[spotify apple_music ytmusic], circle: 'Cover Circle', name: 'Cover Album')
      album.spotify_album.update!(payload: SPOTIFY_IMAGES)

      get admin_resources_url('albums'), params: { view: 'covers' }

      assert_response :success
      assert_select 'table', count: 0
      assert_select '.adm-cover', count: 1 do
        assert_select 'img[src=?]', 'https://images.example/300.jpg'
        assert_select 'a.adm-cover-link[href=?]', admin_resource_path('albums', album), text: 'Cover Album'
        assert_select 'small', text: 'Cover Circle'
        assert_select 'a[href=?]', admin_track_original_song_assignments_path(album: album.jan_code), text: '未設定 2曲'
        assert_equal(['LINE MUSIC: なし'], css_select('.adm-svc .adm-vh').map(&:text))
        assert_select '.adm-cover-marks small[aria-hidden=true]', text: 'なし'
      end
      assert_empty css_select('.translation_missing')
    end

    test 'marks nothing on an album that needs no work' do
      album = create_catalog_album('9794000000020')
      album.tracks.each { it.original_songs << create_admin_original_song('COVER-001') }

      get admin_resources_url('albums'), params: { view: 'covers' }

      assert_select '.adm-cover', count: 1
      assert_select '.adm-cover-marks', count: 0
    end

    test 'opens with the view chosen last' do
      create_catalog_album('9794000000030')

      get admin_resources_url('albums')

      assert_view 'リスト'
      assert_select 'table.adm-table'

      get view_link('ジャケット')

      assert_view 'ジャケット'

      get admin_resources_url('albums'), params: { filters: { not_delivered: 'any' } }

      assert_view 'ジャケット'

      get admin_resources_url('albums')
      get view_link('リスト')
      get admin_resources_url('albums')

      assert_view 'リスト'
    end

    # Turbo はリンクに触れただけで先読みする。続きの読み込みも、別のタブで選んだ後に届くことがある。
    test 'does not take a background request as a choice' do
      create_catalog_album('9794000000040')

      [{ 'X-Sec-Purpose' => 'prefetch' }, { 'X-Requested-With' => 'XMLHttpRequest' }].each do |headers|
        get admin_resources_url('albums'), params: { view: 'covers' }, headers: headers

        assert_select '.adm-cover', count: 1

        get admin_resources_url('albums')

        assert_view 'リスト'
      end

      assert_select '.adm-seg--view a:not([data-turbo-prefetch=false])', count: 0
    end

    test 'keeps loading the same view even when it was only remembered' do
      (Resource::DEFAULT_ITEMS + 1).times { |index| Album.create!(jan_code: format('97940001%05d', index)) }
      get admin_resources_url('albums'), params: { view: 'covers' }
      get admin_resources_url('albums')
      next_url = css_select('[data-admin-infinite-scroll-next-url-value]').sole['data-admin-infinite-scroll-next-url-value']
      get admin_resources_url('albums'), params: { view: 'list' }

      get next_url, headers: { 'X-Requested-With' => 'XMLHttpRequest' }

      assert_select 'ul[data-admin-infinite-scroll-target=rows] > li.adm-cover', count: 1
    end

    test 'keeps the view given in the url while searching, sorting and clearing' do
      create_catalog_album('9794000000050', name: 'Kept Cover')

      get admin_resources_url('albums'), params: { view: 'covers', q: 'Kept', page: 1 }

      assert_select 'form[role=search] input[type=hidden][name=view][value=covers]'
      assert_select 'form[role=search] a[href=?]', admin_resources_path('albums', view: 'covers'), text: '解除'
      assert_equal({ 'view' => 'list', 'q' => 'Kept' }, query_of(view_link('リスト')))
      assert_equal(%w[サークル 曲数 原曲 配信日], css_select('.adm-sortbar a').map(&:text))
      css_select('.adm-sortbar a').each { assert_equal %w[covers Kept], query_of(it['href']).values_at('view', 'q') }
    end

    test 'shows the value the albums are sorted by' do
      create_catalog_album('9794000000060', tracks: 1, name: 'Short Album')
      create_catalog_album('9794000000061', tracks: 3, name: 'Long Album').ytmusic_album.update!(distributed_on: Date.new(2026, 9, 30))

      get admin_resources_url('albums'), params: { view: 'covers', sort: 'tracks_count', direction: 'desc' }

      assert_equal(['Long Album', 'Short Album'], css_select('.adm-cover-link').map(&:text))
      assert_equal(['曲数 3', '曲数 1'], css_select('.adm-cover > small').map(&:text))
      assert_select '.adm-sortbar a[aria-current=true]', count: 1
      assert_select '.adm-sortbar a[aria-current=true][aria-label=?]', '曲数（降順）'

      get admin_resources_url('albums'), params: { view: 'covers', sort: 'distributed_on', direction: 'desc' }

      assert_equal(['配信日 2026-09-30'], css_select('.adm-cover > small').map(&:text))

      get admin_resources_url('albums'), params: { view: 'covers' }

      assert_select '.adm-cover > small', count: 0
    end

    test 'falls back to the list for unknown views and lists without covers' do
      create_catalog_album('9794000000070')

      [['albums', { view: 'mosaic' }], ['albums', { view: { covers: '1' } }], ['tracks', { view: 'covers' }]].each do |key, params|
        get admin_resources_url(key), params: params

        assert_response :success, key
        assert_select 'table.adm-table', { count: 1 }, key
        assert_select '.adm-cover', { count: 0 }, key
      end

      assert_select '.adm-seg--view', count: 0
    end

    test 'does not run more queries as covers increase' do
      create_catalog_album('9794000000081', tracks: 2, circle: 'Query Circle 1')
      get admin_resources_url('albums'), params: { view: 'covers' }
      few = count_queries { get admin_resources_url('albums') }
      (2..8).each { create_catalog_album("979400000008#{it}", tracks: 2, circle: "Query Circle #{it}") }
      many = count_queries { get admin_resources_url('albums') }

      assert_select '.adm-cover', count: 8
      assert_equal few, many
    end

    private

    def assert_view(label)
      assert_select '.adm-seg--view a[aria-current=page]', count: 1, text: label
    end

    def view_link(label) = css_select('.adm-seg--view a').find { it.text == label }['href']

    def query_of(path) = Rack::Utils.parse_nested_query(URI.parse(path).query)

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
