# frozen_string_literal: true

require 'test_helper'

module Admin
  class AlbumReleasesTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test '配信日の新しい順にまとめ、複数の配信データがあるアルバムは最初の確定日に一度だけ表示する' do
      older = release('9794100000003', '2025-03-01')
      YtmusicAlbum.create!(album: older, browse_id: 'another', name: 'Another', distributed_on: '2026-11-01')
      release('9794100000002', '2026-09-30')
      recent = release('9794100000001', '2026-09-30')
      recent.ytmusic_album.update!(payload: { thumbnails: [{ url: 'https://images.example/cover=w640-h640' }] })
      release('9794100000004', '2026-10-01').ytmusic_album.update!(distribution_source: 'degraded')
      Album.create!(jan_code: '9794100000005')

      get admin_resources_url('albums'), params: { sort: 'distributed_on', direction: 'asc' }
      get view_link('配信日別')

      assert_response :success
      assert_select '.adm-seg--view a[aria-current=page]', text: '配信日別'
      assert_select '[data-admin-total-count="5"]'
      assert_equal %w[2026-09-30 2025-03-01 pending], css_select('.adm-release-day').pluck('data-group')
      assert_select '.adm-release-day[data-group="2026-09-30"]' do
        assert_select 'h2 small', text: '2枚'
        assert_select '.adm-cover', count: 2
        assert_select 'img[src=?]', 'https://images.example/cover=w300-h300'
        assert_select 'a[href=?]', admin_resource_path('albums', recent)
      end
      assert_select '.adm-release-day[data-group=pending] .adm-cover', count: 2
      assert_select '.adm-sortbar, input[name=sort], .translation_missing', count: 0
    end

    test 'サークルと原曲未設定と日付を組み合わせ、未設定曲数から原曲付けを開ける' do
      album = release('9794100000010', '2026-09-30', tracks: 2, circle: 'Circle A')
      song = create_admin_original_song('RELEASE-001')
      album.tracks.first.original_songs << song
      release('9794100000011', '2026-09-30', circle: 'Circle A').tracks.first.original_songs << song
      release('9794100000012', '2026-09-30', circle: 'Circle B')
      release('9794100000013', '2025-03-01', circle: 'Circle A')
      filters = { tracks_original_songs: 'missing' }

      get admin_resources_url('albums'), params: { view: 'releases', q: 'Circle', filters:, released_on: '2026-09-30' }

      assert_select '.adm-cover', count: 2
      get css_select('.adm-cover-circle a').find { it.text == 'Circle A' }['href']

      assert_response :success
      assert_select 'input[type=checkbox][checked][name=?]', 'filters[tracks_original_songs]'
      assert_select 'select[name=released_on] option[selected]', text: '2026-09-30（1枚）'
      assert_select '.adm-cover', count: 1
      assert_select '.adm-cover-circle', text: 'Circle A'
      assert_select 'a[href=?]', admin_track_original_song_assignments_path(album: album.jan_code), text: '未設定 1曲'
      assert_select 'form a[href=?]', admin_resources_path('albums', view: 'releases'), text: '解除'
      assert_select '.adm-chip', text: /Circle A/
      assert_equal admin_resources_path('albums', view: 'covers', q: 'Circle', filters: filters.merge(circle: album.circles.first.id)), view_link('ジャケット')
    end

    test '配信日を指定して該当なしになっても条件を確認して解除できる' do
      album = release('9794100000020', nil)
      get admin_resources_url('albums'), params: { view: 'releases', released_on: 'pending' }

      assert_select '.adm-cover-link[href=?]', admin_resource_path('albums', album)
      get admin_resources_url('albums'), params: { view: 'releases', released_on: '2026-09-30' }

      assert_select 'select[name=released_on] option[selected]', text: '2026-09-30'
      assert_select '.adm-empty a[href=?]', admin_resources_path('albums', view: 'releases')
    end

    test '同じ配信日の続きでも日別の総数と検索条件を保ち、重複しない' do
      total = Resource::DEFAULT_ITEMS + 1
      total.times { |index| release(format('97941001%05d', index), '2026-09-30', circle: 'Large') }
      get admin_resources_url('albums'), params: { view: 'releases', q: 'Large', released_on: '2026-09-30' }
      first_page = css_select('.adm-cover-link').pluck('href')

      assert_equal Resource::DEFAULT_ITEMS, first_page.size
      get css_select('[data-admin-infinite-scroll-next-url-value]').sole['data-admin-infinite-scroll-next-url-value'], headers: { 'X-Requested-With' => 'XMLHttpRequest' }

      assert_select '.adm-release-day h2 small', text: "#{total}枚"
      assert_select 'input[name=q][value=Large]'
      assert_select 'select[name=released_on] option[selected][value="2026-09-30"]'
      assert_not_includes first_page, css_select('.adm-cover-link').sole['href']
    end

    private

    def release(jan, date, **)
      album = create_catalog_album(jan, services: [:ytmusic], **)
      album.ytmusic_album.update!(distributed_on: date)
      album
    end

    def view_link(label) = css_select('.adm-seg--view a').find { it.text == label }['href']
  end
end
