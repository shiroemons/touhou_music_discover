# frozen_string_literal: true

require 'test_helper'

module Admin
  class RemainingAlbumsTest < ActiveSupport::TestCase
    include AdminHomeScenarios

    test 'orders the albums by what to work on first and shows each of them once' do
      register_finished_album('9797000000010')
      register_finished_album('9797000000060', services: %i[spotify apple_music])
      replace = register_finished_album('9797000000050')
      offer_replacement(replace, 'line-new')
      short = register_finished_album('9797000000040')
      short.ytmusic_album.update!(total_tracks: 2)
      register_finished_album('9797000000030', circle: nil)
      # サークルも LINE MUSIC もないが、先にやる原曲付けにだけ出す。
      register_album('9797000000020', circle: nil, tracks: 2, services: %i[spotify apple_music ytmusic])

      assert_equal([
                     [:originals, '9797000000020', routes.admin_track_original_song_assignments_path(album: '9797000000020')],
                     [:missing_circles, '9797000000030', routes.admin_resource_path('albums', Album.find_by!(jan_code: '9797000000030'))],
                     [:ytmusic_tracks, '9797000000040', routes.admin_resource_path('ytmusic_albums', short.ytmusic_album)],
                     [:line_music_replacements, '9797000000050', routes.admin_resource_path('line_music_albums', replace.line_music_album)],
                     [:undelivered, '9797000000060', routes.admin_resource_path('albums', Album.find_by!(jan_code: '9797000000060'))]
                   ], items.map { [it.key, it.jan_code, it.href] })
      assert_equal 2, items.first.missing_tracks_count
      assert_equal %i[ytmusic line_music], items.last.absent_services.map(&:key)
    end

    test 'puts the albums that compete for the same replacement next to each other' do
      %w[9797000000030 9797000000020 9797000000010].zip(%w[line-a line-b line-a]).each do |jan_code, line_music_id|
        offer_replacement(register_finished_album(jan_code), line_music_id)
      end

      assert_equal %w[9797000000030 9797000000010 9797000000020], items.map(&:jan_code)
    end

    test 'leaves out the albums that a running import may still complete' do
      register_album('9797000000010', registered_at: 2.days.ago, circle: nil)
      register_album('9797000000020', registered_at: 5.minutes.ago, circle: nil)
      register_finished_album('9797000000030', registered_at: 5.minutes.ago, services: %i[spotify])
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)

      while_running(run) { assert_equal %w[9797000000010], items.map(&:jan_code) }
    end

    test 'does not run more queries as the albums increase' do
      few, many = [1..1, 2..8].map do |range|
        range.each { |index| register_album("979700000010#{index}", services: %i[spotify]) }
        items
        count_queries { items }
      end

      assert_equal few, many
    end

    private

    def items = RemainingAlbums.new(queue: OriginalSongQueue.ready).items

    def routes = Rails.application.routes.url_helpers

    def offer_replacement(album, line_music_id)
      LineMusicAlbumReplacementCandidate.create!(line_music_album: album.line_music_album, line_music_id:, name: line_music_id)
    end

    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
