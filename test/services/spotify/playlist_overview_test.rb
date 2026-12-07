# frozen_string_literal: true

require 'test_helper'

module Spotify
  class PlaylistOverviewTest < ActiveSupport::TestCase
    include SpotifyPlaylistUpdates

    test 'tells a missing login, a usable one and an expired one apart' do
      assert_equal :signed_out, PlaylistOverview.new(nil).connection
      assert_equal :connected, overview.connection
      assert_equal :expired, PlaylistOverview.new(SecureRandom.uuid).connection
    end

    test 'asks for a new login without logging the tokens when the stored login is broken' do
      redis_set(auth_key, '{"token":"SECRET_TOKEN"')

      log = capture_log { assert_equal :expired, overview.connection }

      assert_match 'Redis の認証情報を読めません', log
      assert_no_match 'SECRET_TOKEN', log
    end

    test 'reports an unreachable Redis instead of raising' do
      with_unreachable_playlist_redis do
        assert_equal :unavailable, overview.connection
        assert_nil overview.last_update
      end
    end

    test 'has no last update before the first one' do
      assert_nil overview.last_update
      assert(overview.targets.none?(&:last_update))
    end

    test 'trusts the lock to tell a running update from an interrupted one' do
      store_update(locked: true)

      assert_equal :running, overview.last_update.state
      assert_not overview.targets.first.retry?

      store_update(locked: false)

      assert_equal :interrupted, overview.last_update.state
      assert_predicate overview.targets.first, :retry?
    end

    test 'tells how the last update ended' do
      store_update(status: 'completed', failed_count: 0)

      assert_equal :completed, overview.last_update.state

      store_update(status: 'completed', failed_count: 3)

      assert_equal :partial, overview.last_update.state
      assert_not overview.targets.first.retry?

      store_update(status: 'error')

      assert_equal :failed, overview.last_update.state
      assert_predicate overview.targets.first, :retry?
    end

    test 'attaches the last update only to its own type' do
      store_update(update_type: 'pc98', status: 'completed')

      assert_equal %w[pc98], overview.targets.select(&:last_update).map(&:type)
    end

    test 'ignores a record it cannot read' do
      store_update(update_type: 'unknown')

      assert_nil overview.last_update

      redis_set(update_key, '{broken')

      assert_nil overview.last_update
    end

    test 'reads the record the update service writes' do
      store_update(update_type: 'pc98')
      PlaylistUpdateService.call(update_type: 'pc98', spotify_session: nil, user_id: @user.id)

      assert_equal ['pc98', :completed], [overview.last_update.type, overview.last_update.state]
    end

    test 'counts the original songs an update covers in one query' do
      create_original_songs

      assert_queries_count(1) do
        assert_equal [1, 0, 0, 0, 0], overview.targets.map(&:songs_count)
      end
    end

    test 'counts only the playlists fetched for this account' do
      %w[playlist-user playlist-user someone-else].each_with_index do |spotify_user_id, index|
        SpotifyPlaylist.create!(spotify_id: "PL#{index}", name: "playlist #{index}", spotify_user_id:)
      end

      assert_equal 2, overview.playlists_count
    end

    private

    def overview = PlaylistOverview.new(@user.id)

    # 更新の対象は、重複を除いた 5 種別の原曲だけ。
    def create_original_songs
      windows, other = { 'TEST_OVW' => :windows, 'TEST_OVO' => :other }.map do |code, original_type|
        Original.create!(code:, title: code, short_title: code, original_type:, series_order: 9990)
      end
      [[windows, false], [windows, true], [other, false]].each_with_index do |(original, is_duplicate), index|
        OriginalSong.create!(code: "TEST_OVS#{index}", original_code: original.code, title: "song #{index}", track_number: index, is_duplicate:)
      end
    end

    def capture_log
      output = StringIO.new
      logger = ActiveSupport::Logger.new(output)
      Rails.logger.broadcast_to(logger)
      yield
      output.string
    ensure
      Rails.logger.stop_broadcasting_to(logger)
    end
  end
end
