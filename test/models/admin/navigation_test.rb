# frozen_string_literal: true

require 'test_helper'

module Admin
  class NavigationTest < ActiveSupport::TestCase
    test 'lists seven items in order and marks only the current one' do
      navigation = build(controller_name: 'dashboard')

      assert_equal %i[home assignments albums tracks circles originals streaming], navigation.items.map(&:key)
      assert_equal [:home], navigation.items.select(&:current).map(&:key)
    end

    test 'shows the badge only while original songs remain unassigned' do
      assert_nil build(original_song_count: 0).items.find { |item| item.key == :assignments }.badge
      assert_equal 351, build(original_song_count: 351).items.find { |item| item.key == :assignments }.badge
    end

    test 'keeps the album and track lists in their own sections' do
      assert_equal :albums, build(resource_key: 'albums').section
      assert_equal :tracks, build(resource_key: 'tracks').section
      assert_equal :circles, build(resource_key: 'circles').section
    end

    test 'treats assignment screens and the auto assign action as assignments' do
      assert_equal :assignments, build(controller_name: 'original_song_assignments').section
      assert_equal :assignments, build(controller_name: 'actions', resource_key: 'tracks', action_key: 'auto_assign_original_songs').section
      assert_equal :tracks, build(controller_name: 'actions', resource_key: 'tracks', action_key: 'other').section
    end

    test 'shows original song and original tabs under originals' do
      navigation = build(resource_key: 'originals')

      assert_equal :originals, navigation.section
      assert_equal %i[original_songs originals original_usage], navigation.tabs.map(&:key)
      assert_equal [:originals], navigation.tabs.select(&:current).map(&:key)
      assert_empty navigation.sub_tabs
    end

    test 'puts the chart tab after the circle list' do
      list = build(resource_key: 'circles')
      chart = build(controller_name: 'circle_totals', resource_key: 'circles')

      assert_equal %i[circles circle_totals], list.tabs.map(&:key)
      assert_equal [:circles], list.tabs.select(&:current).map(&:key)
      assert_equal :circles, chart.section
      assert_equal [:circle_totals], chart.tabs.select(&:current).map(&:key)
    end

    test 'shows service tabs and second level tabs for streaming resources' do
      navigation = build(resource_key: 'spotify_track_audio_features')

      assert_equal :streaming, navigation.section
      assert_equal %i[spotify apple_music ytmusic line_music artists], navigation.tabs.map(&:key)
      assert_equal [:spotify], navigation.tabs.select(&:current).map(&:key)
      assert_equal %i[albums tracks audio_features playlists], navigation.sub_tabs.map(&:key)
      assert_equal [:audio_features], navigation.sub_tabs.select(&:current).map(&:key)
    end

    test 'omits second level tabs for the target artists tab' do
      navigation = build(resource_key: 'master_artists')

      assert_equal [:artists], navigation.tabs.select(&:current).map(&:key)
      assert_empty navigation.sub_tabs
    end

    test 'has no tabs outside originals and streaming' do
      assert_empty build(controller_name: 'dashboard').tabs
      assert_empty build(resource_key: 'albums').tabs
    end

    private

    def build(controller_name: 'resources', resource_key: nil, action_key: nil, original_song_count: 0)
      Navigation.new(controller_name:, resource_key:, action_key:, original_song_count:)
    end
  end
end
