# frozen_string_literal: true

require 'test_helper'

module Admin
  class SearchesControllerTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'shows matches by kind and leaves out kinds without matches' do
      album = create_catalog_album('9794000000010', circle: 'Crossing Circle', name: 'Crossing Album')
      create_admin_original_song('CROSS-001', title: 'Crossing Song')
      create_catalog_album('9794000000011', circle: 'Other Circle', name: 'Other Album')

      get admin_search_url, params: { q: ' crossing ' }

      assert_response :success
      assert_equal(%w[albums tracks circles original_songs], css_select('.adm-found-group').pluck('data-resource'))
      assert_select '[data-resource=albums] .adm-title-link[href=?]', admin_resource_path('albums', album), text: 'Crossing Album'
      assert_empty css_select('.translation_missing')

      get admin_search_url, params: { q: 'Crossing Song' }

      assert_equal(%w[original_songs], css_select('.adm-found-group').pluck('data-resource'))
    end

    test 'links to the list narrowed by the same words when there are more matches' do
      10.times { |index| create_catalog_album("979400000002#{index}", name: 'Many Album') }

      get admin_search_url, params: { q: 'Many Album' }

      assert_select '[data-resource=albums] tbody:not(.adm-roomy) tr', count: 8
      assert_select '[data-resource=albums] tbody.adm-roomy tr', count: 2
      link = css_select('[data-resource=albums] .adm-found-head a').first

      assert_equal '10件すべてを見る', link.text

      get link['href']

      assert_select '[data-admin-total-count=?]', '10'
    end

    test 'opens the record when a JAN or an ISRC decides it' do
      album = create_catalog_album('9794000000030')
      track = album.tracks.first

      get admin_search_url, params: { q: " #{album.jan_code} " }

      assert_redirected_to admin_resource_path('albums', album)

      get admin_search_url, params: { q: track.isrc.downcase }

      assert_redirected_to admin_resource_path('tracks', track)
    end

    test 'lets the user choose when tracks on several albums share an ISRC' do
      track = create_catalog_album('9794000000040').tracks.first
      other = create_catalog_album('9794000000041').tracks.first
      other.update!(isrc: track.isrc)

      get admin_search_url, params: { q: track.isrc }

      assert_response :success
      assert_select '[data-resource=tracks] tbody tr', count: 2
    end

    test 'explains what can be searched and when nothing matches' do
      get admin_search_url

      assert_response :success
      assert_select '.adm-found-group, .adm-empty', count: 0
      assert_select 'main input[name=q][autofocus]'

      get admin_search_url, params: { q: '<b>nothing</b>' }

      assert_response :success
      assert_select '.adm-empty p', text: '「<b>nothing</b>」に一致するものはありません。'
      assert_select '.adm-empty b', count: 0
    end

    test 'is offered on every screen except its own' do
      get admin_root_url

      assert_select '.adm-top form[role=search][action=?]', admin_search_path

      get admin_search_url

      assert_select '.adm-top form[role=search]', count: 0
      assert_select 'main form[role=search][action=?]', admin_search_path
    end
  end
end
