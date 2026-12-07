# frozen_string_literal: true

require 'test_helper'

module Admin
  class ResourceListsTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'shows an album with its circle, delivery and unassigned tracks' do
      album = create_catalog_album('9792000000010', tracks: 2, services: %i[spotify ytmusic], circle: 'List Circle', name: 'List Album')
      album.ytmusic_album.update!(total_tracks: 3, distributed_on: Date.new(2026, 9, 30))

      get admin_resources_url('albums')

      assert_response :success
      assert_equal(%w[名前 サークル 配信 曲数 原曲 配信日], css_select('thead th').map { it.text.squish })
      assert_select '[data-admin-total-count=?]', '1'
      assert_select '.adm-title-link[href=?]', admin_resource_path('albums', album), text: 'List Album'
      assert_select '.adm-title-sub', text: album.jan_code
      assert_select 'td[data-label=?]', 'サークル', text: 'List Circle'
      assert_select '.adm-svc[data-state=delivered] .adm-vh', text: 'Spotify: 配信あり'
      assert_select '.adm-svc[data-state=short] .adm-vh', text: 'YouTube Music: 曲が足りない'
      assert_select '.adm-svc[data-state=absent] .adm-vh', text: 'LINE MUSIC: なし'
      assert_select 'td a[href=?]', admin_track_original_song_assignments_path(album: album.jan_code), text: '未設定 2曲'
      assert_select 'td[data-label=?]', '配信日', text: '2026-09-30'
    end

    test 'opens every resource list with and without records' do
      Resource.all.each do |resource|
        get admin_resources_url(resource.key)

        assert_response :success, resource.key
        assert_select 'h1', resource.label
        assert_select '.adm-empty', count: 1
      end

      create_catalog_album('9792000000020', circle: 'List Circle')
      create_admin_original_song('LIST-001')
      keys = StreamingService.all.flat_map { [it.albums_resource, it.tracks_resource] }

      ['albums', 'tracks', 'circles', 'originals', 'original_songs', *keys].each do |key|
        get admin_resources_url(key)

        assert_response :success, key
        assert_select 'tbody tr.adm-row', { count: 1 }, key
        assert_empty css_select('.translation_missing'), key
      end
    end

    test 'starts sorting numbers from the largest and names from the first' do
      create_catalog_album('9792000000030')

      get admin_resources_url('albums')

      assert_select 'th a[href=?]', admin_resources_path('albums', direction: 'desc', sort: 'tracks_count')
      assert_select 'th a[href=?]', admin_resources_path('albums', direction: 'asc', sort: 'circle_name')

      get admin_resources_url('albums'), params: { sort: 'tracks_count', direction: 'desc' }

      assert_select 'th[aria-sort=?] a[href=?]', 'descending', admin_resources_path('albums', direction: 'asc', sort: 'tracks_count')
    end

    test 'keeps the order while searching and the conditions while sorting' do
      create_catalog_album('9792000000040', services: %i[spotify], name: 'Kept Album')

      get admin_resources_url('albums'), params: { q: 'Kept', sort: 'tracks_count', direction: 'desc', filters: { not_delivered: 'line_music' } }

      assert_response :success
      assert_select 'form[role=search]' do
        assert_select 'input[type=hidden][name=sort][value=?]', 'tracks_count'
        assert_select 'input[type=hidden][name=direction][value=?]', 'desc'
        assert_select 'select[data-active=true] option[selected]', text: 'LINE MUSIC にない'
        assert_select 'a[href=?]', admin_resources_path('albums'), text: '解除'
      end
      query = Rack::Utils.parse_nested_query(URI.parse(css_select('th a').first['href']).query)

      assert_equal 'Kept', query['q']
      assert_equal({ 'not_delivered' => 'line_music' }, query['filters'])
    end

    test 'ignores an unknown sort column' do
      create_catalog_album('9792000000050')

      get admin_resources_url('albums'), params: { sort: 'payload; DROP TABLE albums', direction: 'sideways' }

      assert_response :success
      assert_select 'th[aria-sort]', count: 0
      assert_select 'input[name=sort]', count: 0
    end

    test 'never points list links to a host given in the query' do
      album = create_catalog_album('9792000000055', circle: 'Linked Circle')
      (Resource::DEFAULT_ITEMS + 1).times { |index| album.circles << Circle.create!(name: "Linked Circle #{index}") }
      injected = { host: 'evil.example', protocol: 'https', script_name: '//evil.example', only_path: 'false', controller: 'x' }

      get admin_resources_url('circles'), params: injected.merge(scroll: 'pagination', filters: {})
      paths = css_select('th a, .adm-pagination a').pluck('href')
      get admin_resources_url('albums'), params: injected.merge(filters: { circle: album.circles.first.id })
      paths += css_select('th a, .adm-chip a').pluck('href')

      assert_operator paths.size, :>, 6
      paths.each { assert_match(%r{\A/admin/(circles|albums)(\?|\z)}, it) }
    end

    test 'follows a count to the list narrowed by that record' do
      album = create_catalog_album('9792000000060', circle: 'Followed Circle')
      create_catalog_album('9792000000061', circle: 'Other Circle')
      circle = Circle.find_by!(name: 'Followed Circle')
      original_song = create_admin_original_song('LIST-010', title: 'Followed Song')
      album.tracks.first.original_songs << original_song

      get admin_resources_url('circles'), params: { q: circle.name }

      link = css_select('td[data-type=number] a').first

      assert_equal '1', link.text

      get link['href']

      assert_response :success
      assert_select '[data-admin-total-count=?]', '1'
      assert_select '.adm-chip', text: /サークル: Followed Circle/
      assert_select '.adm-chip a[href=?]', admin_resources_path('albums')

      get admin_resources_url('original_songs'), params: { q: original_song.code }
      get css_select('td[data-type=number] a').first['href']

      assert_response :success
      assert_select '[data-admin-total-count=?]', '1'
      assert_select '.adm-chip', text: /原曲: Followed Song/
    end

    test 'narrows tracks by the work their original songs come from' do
      both, single, other = create_catalog_album('9792000000065', tracks: 3).tracks.order(:isrc).to_a
      songs = %w[LIST-015 LIST-016].map { create_admin_original_song(it, original_code: 'LIST-WORK') }
      both.original_songs << songs
      single.original_songs << songs.first
      other.original_songs << create_admin_original_song('LIST-017')

      get admin_resources_url('tracks'), params: { filters: { original: 'LIST-WORK' } }

      assert_response :success
      assert_select '[data-admin-total-count=?]', '2'
      assert_equal([both, single].map { admin_resource_path('tracks', it) }.sort, css_select('.adm-title-link').pluck('href').sort)
      assert_select '.adm-chip', text: /原作: Original LIST-WORK/
      assert_select '.adm-chip a[href=?]', admin_resources_path('tracks')
    end

    test 'shows how many more original songs a track has' do
      track = create_catalog_album('9792000000070').tracks.first
      track.original_songs << %w[LIST-021 LIST-022 LIST-023].map { create_admin_original_song(it, title: "Song #{it}") }

      get admin_resources_url('tracks')

      assert_select '.adm-songs > span:first-child', text: 'Song LIST-021'
      assert_select '.adm-songs > .adm-faint', text: 'ほか2曲'
    end

    test 'opens the list even when a record has an unknown type' do
      original = create_admin_original_song('LIST-030', original_code: 'UNKNOWN').original
      artist = MasterArtist.create!(name: 'Unknown Artist', key: 'unknown', streaming_type: 'spotify')
      # 検証を通らない一括投入と同じ状態にする
      [original, artist].zip(%w[original_type streaming_type]) do |record, column|
        table = record.class
        table.lease_connection.execute("UPDATE #{table.quoted_table_name} SET #{column} = 'unknown'")
      end

      { 'originals' => original, 'master_artists' => artist }.each do |key, record|
        get admin_resources_url(key)

        assert_response :success, key
        assert_select 'tbody a.adm-title-link[href=?]', admin_resource_path(key, record)
      end
    end

    test 'explains every action and puts those that overwrite saved data last' do
      groups = %w[add overwrite]
      Resource.all.each do |resource|
        get admin_resources_url(resource.key)
        menu = css_select('#admin-list-menu > [data-group], #admin-list-menu > a').slice_before { it['data-group'] }
        offered = menu.to_h { |heading, *links| [heading['data-group'], links.map { [it['href'], it.at('b').text, it.at('small').text] }] }
        expected = resource.actions.select(&:collection?).group_by { it.dangerous? ? 'overwrite' : 'add' }

        assert_equal [*groups, 'services'] & offered.keys, offered.keys, resource.key
        groups.each do |group|
          links = expected.fetch(group, []).map { [admin_resource_action_path(resource.key, it.key), it.name, it.hint] }

          assert_equal links, offered.fetch(group, []), resource.key
        end
      end

      get admin_resources_url('spotify_albums')

      assert_select '.adm-menu-services a[href=?]', 'https://open.spotify.com/', text: 'Spotify'
    end

    test 'offers manual creation only for master data' do
      creatable = Resource.all.select do |resource|
        get admin_resources_url(resource.key)
        css_select('.adm-page-head a[href$="/new"]').any?
      end

      assert_equal %w[circles master_artists original_songs originals], creatable.map(&:key).sort
    end

    test 'explains when nothing matches and offers a way back' do
      get admin_resources_url('albums'), params: { q: 'definitely-no-admin-record-9d3f2f' }

      assert_response :success
      assert_select '[data-admin-total-count=?]', '0'
      assert_select '.adm-empty p', '条件に一致するレコードがありません。'
      assert_select '.adm-empty a[href=?]', admin_resources_path('albums'), text: '条件をすべて外す'
      assert_select 'table', count: 0
    end

    test 'does not run more queries as rows increase' do
      %w[albums tracks circles spotify_albums spotify_tracks ytmusic_tracks].each do |key|
        Album.transaction do
          create_catalog_album('9792000000101', tracks: 2, circle: 'Query Circle 1')
          get admin_resources_url(key)
          few = count_queries { get admin_resources_url(key) }
          (2..8).each { create_catalog_album("979200000010#{it}", tracks: 2, circle: "Query Circle #{it}") }
          many = count_queries { get admin_resources_url(key) }

          assert_operator css_select('tbody tr').size, :>=, 8, key
          assert_equal few, many, key
          raise ActiveRecord::Rollback
        end
      end
    end

    private

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
