# frozen_string_literal: true

require 'test_helper'

module Admin
  class RelationPreviewsTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'shows the albums of a circle by name and passes the rest to the list' do
      codes = Array.new(RelationSection::PREVIEW_LIMIT + 1) { |index| (9_794_000_000_000 + index).to_s }
      codes.each { create_catalog_album(it, services: %i[spotify], circle: 'Preview Circle', name: "Preview #{it}") }
      circle = Circle.find_by!(name: 'Preview Circle')

      get admin_resource_url('circles', circle)

      assert_response :success
      assert_select 'h1', 'Preview Circle'
      assert_select '.adm-related--covers > li:not(.adm-roomy) .admin-relation-record-label', count: RelationSection::PREVIEW_LIMIT
      assert_select '.adm-related--covers > li.adm-roomy .admin-relation-record-label', count: 1
      assert_select '.admin-relation-record-label', text: "Preview #{codes.last}"
      assert_select '.admin-relation-record-meta', text: codes.last

      get css_select('.adm-relation a').find { it.text.include?('21件を一覧で見る') }['href']

      assert_response :success
      assert_select '[data-admin-total-count=?]', '21'
    end

    test 'shows the tracks of an original song by name without the link when all of them fit' do
      album = create_catalog_album('9794000000100', tracks: 2, services: %i[spotify], name: 'Arranged')
      original_song = create_admin_original_song('PREVIEW-001', title: 'Previewed Song')
      album.tracks.each { it.original_songs << original_song }

      get admin_resource_url('original_songs', original_song)

      assert_response :success
      assert_select '.admin-relation-title', text: '楽曲', count: 1
      assert_select '.admin-relation-record-label', text: 'Arranged 1'
      assert_select '.admin-relation-record-meta', text: 'Arranged / 9794000000100-1'
      assert_select '.adm-relation a', text: /一覧で見る/, count: 0
    end

    test 'does not run more queries as related albums increase' do
      create_catalog_album('9794000000200', circle: 'Query Circle')
      circle = Circle.find_by!(name: 'Query Circle')
      get admin_resource_url('circles', circle)
      few = count_queries { get admin_resource_url('circles', circle) }
      (1..6).each { create_catalog_album("979400000020#{it}", circle: 'Query Circle') }

      assert_equal(few, count_queries { get admin_resource_url('circles', circle) })
    end

    private

    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
