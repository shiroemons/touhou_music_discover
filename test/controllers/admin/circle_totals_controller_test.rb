# frozen_string_literal: true

require 'test_helper'

module Admin
  class CircleTotalsControllerTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'opens as the second tab of circles and leaves the list as it is' do
      get admin_circle_totals_url, params: { resource: 'circles' }

      assert_response :success
      assert_select 'h1', 'アルバム数・楽曲数'
      assert_equal(%w[サークル アルバム数・楽曲数], css_select('.adm-tabs a').map(&:text))
      assert_equal(['アルバム数・楽曲数'], css_select('.adm-tabs a[aria-current=page]').map(&:text))
      assert_select 'nav#admin-navigation a[aria-current=page]', count: 1, text: 'サークル'
      assert_select '.adm-empty', 'アルバムのあるサークルはまだありません。'

      get admin_resources_url('circles')

      assert_select '.adm-tabs a[aria-current=page][href=?]', admin_resources_path('circles')
    end

    test 'every number matches the list it opens' do
      prepare_circles
      get admin_circle_totals_url

      assert_empty css_select('.translation_missing')
      links = css_select('[data-usage-count]').map { [it['href'], it['data-usage-count'], it.text.squish] }

      assert_equal 8, links.size
      links.each do |href, count, text|
        assert_includes text, count

        get href

        assert_response :success, href
        assert_select '[data-admin-total-count=?]', count, { count: 1 }, href
      end
    end

    test 'draws the albums and the tracks of each circle and switches the order' do
      prepare_circles

      get admin_circle_totals_url

      assert_equal ['アルバムの多い順'], selected_switches
      assert_equal ['2〜4枚 1サークル', '1枚 1サークル'], headings
      assert_equal(['1 Alpha 2枚 2曲', '2 Beta 1枚 5曲'], rows)
      assert_equal(['--v: 1.0', '--v: 0.4', '--v: 0.5', '--v: 1.0'], css_select('.adm-usage-circle .adm-meter i').pluck('style'))
      assert_select '.adm-usage-circle a[href=?]', admin_resource_path('circles', Circle.find_by!(name: 'Alpha')), text: 'Alpha'
      assert_select '[data-turbo-prefetch=false] [data-usage-count]', minimum: 1

      get css_select('.adm-usage .adm-seg a').find { it.text == '楽曲の多い順' }['href']

      assert_equal ['楽曲の多い順'], selected_switches
      assert_equal ['1〜19曲 2サークル'], headings
      assert_equal(['1 Beta 1枚 5曲', '2 Alpha 2枚 2曲'], rows)

      get admin_circle_totals_url, params: { order: { tracks: '1' } }

      assert_equal ['アルバムの多い順'], selected_switches
    end

    test 'lists circles without albums, even one without a name' do
      prepare_circles
      empty = Circle.create!(name: 'Empty')
      # 名前の検証導入前から残る行も表示する。
      Circle.new(name: '').save!(validate: false)

      get admin_circle_totals_url

      assert_equal(%w[Empty （名前なし）], css_select('.adm-usage-unspecified a').map(&:text).sort)
      assert_select '.adm-usage-unspecified a[href=?]', admin_resource_path('circles', empty)
    end

    test 'does not run more queries as circles increase' do
      prepare_circles
      get admin_circle_totals_url
      few = count_queries { get admin_circle_totals_url }
      5.times { |index| create_catalog_album("979530000001#{index}", circle: "More #{index}") }
      many = count_queries { get admin_circle_totals_url }

      assert_select '.adm-usage-circle', count: 7
      assert_equal few, many
    end

    private

    def prepare_circles
      create_catalog_album('9795300000001', circle: 'Alpha')
      create_catalog_album('9795300000002', circle: 'Alpha')
      create_catalog_album('9795300000003', tracks: 5, circle: 'Beta')
      create_catalog_album('9795300000004')
    end

    def selected_switches = css_select('.adm-usage .adm-seg a[aria-current=page]').map(&:text)

    def headings = css_select('.adm-usage-group h2').map { it.text.squish }

    def rows = css_select('.adm-usage-circle').map { it.text.squish }

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
