# frozen_string_literal: true

require 'test_helper'

module Admin
  class OriginalUsagesControllerTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'opens as the third tab of originals and leaves the two lists as they are' do
      get admin_original_usage_url, params: { resource: 'originals' }

      assert_response :success
      assert_select 'h1', 'アレンジ数'
      assert_equal(%w[原曲 原作 アレンジ数], css_select('.adm-tabs a').map(&:text))
      assert_equal(['アレンジ数'], css_select('.adm-tabs a[aria-current=page]').map(&:text))
      assert_select 'nav#admin-navigation a[aria-current=page]', count: 1, text: '原曲・原作'
      assert_select '.adm-empty', '原曲の付いた楽曲はまだありません。'

      %w[original_songs originals].each do |key|
        get admin_resources_url(key)

        assert_select '.adm-tabs a[aria-current=page][href=?]', admin_resources_path(key)
      end
    end

    test 'every number matches the list it opens' do
      prepare_usage
      links = [{}, { by: 'songs' }, { by: 'songs', order: 'original' }].flat_map do |params|
        get admin_original_usage_url, params: params

        assert_response :success
        assert_empty css_select('.translation_missing')
        css_select('[data-usage-count]').map { [it['href'], it['data-usage-count'], it.text.squish] }
      end.uniq

      assert_equal expected_paths.sort, links.map(&:first).uniq.sort
      links.each do |href, count, text|
        assert_includes text, "#{count}曲"

        get href

        assert_response :success, href
        assert_select '[data-admin-total-count=?]', count, { count: 1 }, href
      end
    end

    test 'draws each work with its bar, number and original songs' do
      prepare_usage

      get admin_original_usage_url

      assert_equal(['01. Windows作品', '02. PC-98作品'], css_select('.adm-usage-group h2').map(&:text))
      assert_equal(%w[W-1 W-2 P-1], css_select('.adm-usage-work .adm-usage-name').map(&:text))
      assert_equal(%w[3曲 0曲 1曲], css_select('.adm-usage-work .adm-usage-count').map(&:text))
      assert_equal(['--v: 1.0', '--v: 0.3333'], css_select('.adm-usage-work .adm-meter i').pluck('style'))
      assert_equal(['Song 1 3曲', 'Song 2 1曲', 'Song 3 0曲'], css_select('.adm-usage details').first.css('.adm-usage-cells i').pluck('title'))
      assert_select '.adm-usage details', count: 2
      assert_select 'div.adm-usage-work', count: 1, text: /W-2.*重複のみ/m
      assert_select '[data-turbo-prefetch=false] [data-usage-count]', minimum: 1
    end

    test 'ranks original songs across works' do
      prepare_usage

      get admin_original_usage_url, params: { by: 'songs' }

      assert_equal %w[原曲ごと 多い順], selected_switches
      assert_select 'h2', '上位3曲'
      assert_equal(['Song 1 W-1', 'Song 2 W-1', 'Song 5 P-1'], css_select('.adm-usage-songs .adm-usage-name').map { it.text.squish })
      assert_select 'a[href=?]', admin_resources_path('original_songs', sort: 'arrangements_count', direction: 'desc'), text: 'すべての原曲を一覧で見る'
      assert_select '.adm-usage-unspecified a', count: 1, text: 'オリジナル 1曲'
    end

    test 'switches to the original order without changing the grouping' do
      prepare_usage
      OriginalSong.find('USAGE-2').tracks << Track.where(isrc: %w[9795100000000-2 9795100000000-3 9795100000000-5])

      get admin_original_usage_url

      assert_equal %w[原作ごと 多い順], selected_switches
      assert_equal(['Song 2', 'Song 1', 'Song 3'], opened_song_names)

      get switch_link('原曲順')

      assert_equal %w[原作ごと 原曲順], selected_switches
      assert_equal(['Song 1', 'Song 2', 'Song 3'], opened_song_names)

      get switch_link('原曲ごと')

      assert_equal %w[原曲ごと 原曲順], selected_switches
      assert_equal(['W-1', 'W-2 重複のみ', 'P-1'], css_select('.adm-usage-songs h3').map { it.text.squish })
      assert_equal(['Song 1', 'Song 2', 'Song 3', 'Song 5'], css_select('.adm-usage-songs .adm-usage-name').map(&:text))

      get switch_link('多い順')

      assert_equal %w[原曲ごと 多い順], selected_switches
      assert_equal admin_original_usage_path, switch_link('原作ごと')

      get admin_original_usage_url, params: { by: 'unknown', order: { original: '1' } }

      assert_equal %w[原作ごと 多い順], selected_switches
    end

    test 'opens even when a work has an unknown type or no songs' do
      create_admin_original_song('USAGE-UNKNOWN').tracks << create_catalog_album('9795100000010').tracks
      Original.create!(code: 'USAGE-EMPTY', title: 'Empty Work', short_title: 'Empty Work', original_type: 'other', series_order: 1)
      # 検証を通らない一括投入と同じ状態にする
      Original.lease_connection.execute("UPDATE originals SET original_type = 'unknown' WHERE code = 'O-USAGE-UNKNOWN'")

      get admin_original_usage_url

      assert_response :success
      assert_equal(['06. その他', '未設定'], css_select('.adm-usage-group h2').map(&:text))
      assert_select 'div.adm-usage-work .adm-usage-name', text: 'Empty Work'
    end

    test 'does not run more queries as works and songs increase' do
      prepare_usage
      get admin_original_usage_url
      few = count_queries { get admin_original_usage_url }
      tracks = create_catalog_album('9795100000020', tracks: 3).tracks.to_a
      12.times { |index| create_admin_original_song("USAGE-MORE-#{index}", original_code: "MORE-#{index / 2}").tracks << tracks }
      many = count_queries { get admin_original_usage_url }

      assert_select '.adm-usage-work', count: 9
      assert_equal few, many
    end

    private

    def selected_switches = css_select('.adm-usage .adm-seg a[aria-current=page]').map(&:text)

    def switch_link(label) = css_select('.adm-usage .adm-seg a').find { it.text == label }['href']

    def opened_song_names = css_select('.adm-usage details').first.css('.adm-usage-detail .adm-usage-name').map(&:text)

    def prepare_usage
      tracks = create_catalog_album('9795100000000', tracks: 5).tracks.order(:isrc).to_a
      first, second, _unused, duplicated, elsewhere, original = %w[W-1 W-1 W-1 W-2 P-1 W-9].each_with_index.map do |original_code, index|
        create_admin_original_song("USAGE-#{index + 1}", title: "Song #{index + 1}", original_code:).tap { it.update!(track_number: index + 1) }
      end
      duplicated.update!(is_duplicate: true)
      original.update!(title: 'オリジナル')
      elsewhere.original.update!(original_type: 'pc98')
      first.tracks << tracks.first(3)
      second.tracks << tracks.first
      elsewhere.tracks << tracks.second
      original.tracks << tracks.fourth
    end

    def expected_paths
      [
        { catalog_type: 'touhou_arrangement' }, { catalog_type: 'original_or_other' }, { original_songs_count: 'none' },
        { original: 'W-1' }, { original: 'P-1' },
        *%w[USAGE-1 USAGE-2 USAGE-5 USAGE-6].map { { original_song: it } }
      ].map { admin_resources_path('tracks', filters: it) }
    end

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
