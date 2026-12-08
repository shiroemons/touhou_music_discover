# frozen_string_literal: true

require 'test_helper'

module Admin
  class NavigationControllerTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'opens from the top page without a permanent redirect' do
      get root_url

      assert_response :found
      assert_redirected_to admin_root_url
    end

    test 'renders seven sidebar items with the home item as the current page' do
      get admin_root_url

      assert_response :success
      assert_select 'nav#admin-navigation a', count: 7
      assert_select 'nav#admin-navigation a[aria-current=?]', 'page', count: 1
      assert_select 'nav#admin-navigation a[aria-current=?][href=?]', 'page', admin_root_path
      assert_select '.adm-side-foot a[href=?]', spotify_playlist_updates_path, text: 'プレイリスト更新'
    end

    test 'lets every screen but the two workspaces switch between the centered and the full width' do
      album = create_catalog_album('9796000000010')

      [admin_resources_url('albums'), admin_resource_url('albums', album), admin_edit_resource_url('albums', album),
       admin_track_original_song_assignments_url, admin_original_usage_url, admin_circle_totals_url, admin_search_url].each do |url|
        get url

        assert_select '.adm-main:not(.adm-main--workspace)', count: 1
        assert_select '.adm-page-width[role=group][aria-label="本文の幅"] button', count: 2
      end

      [admin_root_url, admin_track_original_song_assignments_url(album: album.jan_code)].each do |url|
        get url

        assert_select '.adm-main--workspace', count: 1
        assert_select '.adm-page-width', count: 0
      end
    end

    test 'marks the album list as current without tabs' do
      get admin_resources_url('albums')

      assert_response :success
      assert_select 'nav#admin-navigation a[aria-current=?][href=?]', 'page', admin_resources_path('albums')
      assert_select '.adm-tabs', count: 0
      assert_select '.adm-crumbs', /アルバム/
    end

    test 'shows original tabs on the original songs list' do
      get admin_resources_url('original_songs')

      assert_response :success
      assert_select 'nav#admin-navigation a[aria-current=?]', 'page', count: 1
      assert_select '.adm-tabs a', count: 3
      assert_select '.adm-tabs a[aria-current=?][href=?]', 'page', admin_resources_path('original_songs')
    end

    test 'shows two level tabs on streaming lists' do
      get admin_resources_url('spotify_tracks')

      assert_response :success
      assert_select '.adm-tabs:not(.adm-tabs--sub) a', count: 5
      assert_select '.adm-tabs--sub a', count: 4
      assert_select '.adm-tabs--sub a[aria-current=?][href=?]', 'page', admin_resources_path('spotify_tracks')
    end

    test 'keeps the original song assignment item current on the assignment screen' do
      get admin_track_original_song_assignments_url

      assert_response :success
      assert_select 'nav#admin-navigation a[aria-current=?][href=?]', 'page', admin_track_original_song_assignments_path
    end

    test 'keeps the layout hooks used by the drawer and toasts' do
      get admin_root_url

      assert_select 'a.adm-skip[href=?]', '#admin-main-content'
      assert_select 'main#admin-main-content[tabindex=?]', '-1'
      assert_select 'aside#admin-sidebar[data-admin-mobile-nav-target=?]', 'drawer'
      assert_select 'button[data-admin-mobile-nav-target=?][aria-controls=?]', 'open', 'admin-sidebar'
      assert_select '.admin-toast-container[data-controller=?]', 'admin-toast'
      assert_select 'details[data-controller=?]', 'admin-theme'
    end
  end
end
