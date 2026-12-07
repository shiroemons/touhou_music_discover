# frozen_string_literal: true

require 'test_helper'

module Admin
  class OriginalSongQueueTest < ActiveSupport::TestCase
    setup do
      @original_song = OriginalSong.create!(code: 'QUEUE-001', original_code: Original.create!(code: 'QUEUE-O', title: 'Queue', short_title: 'Q', original_type: 'windows', series_order: 1).code, title: 'Queue Song', composer: '', track_number: 1)
      Track.missing_original_songs.find_each { |track| track.original_songs << @original_song }
    end

    test 'counts only albums and tracks that still miss original songs' do
      create_album('9790000000010', missing: 2, assigned: 1)
      create_album('9790000000020', missing: 0, assigned: 2)

      queue = OriginalSongQueue.new

      assert_equal 1, queue.albums_count
      assert_equal 2, queue.tracks_count
    end

    test 'walks every album once in descending JAN order and wraps around' do
      %w[9790000000010 9790000000030 9790000000020].each { |jan_code| create_album(jan_code, missing: 1) }

      queue = OriginalSongQueue.new

      assert_equal %w[9790000000030 9790000000020], queue.first(2).map(&:jan_code)
      assert_equal '9790000000020', queue.jan_code_after('9790000000030')
      assert_equal '9790000000010', queue.jan_code_after('9790000000020')
      assert_equal '9790000000030', queue.jan_code_after('9790000000010')
    end

    test 'lists the other albums from the next one and wraps around' do
      %w[9790000000010 9790000000030 9790000000020].each { |jan_code| create_album(jan_code, missing: 1) }
      create_album('9790000000025', missing: 0, assigned: 1)

      queue = OriginalSongQueue.new

      assert_equal %w[9790000000010 9790000000030], queue.after('9790000000020').map(&:jan_code)
      assert_equal %w[9790000000020 9790000000010 9790000000030], queue.after('9790000000025').map(&:jan_code)
    end

    test 'continues from an album that is already assigned' do
      create_album('9790000000010', missing: 1)
      create_album('9790000000020', missing: 0, assigned: 1)

      assert_equal '9790000000010', OriginalSongQueue.new.jan_code_after('9790000000020')
    end

    test 'has no next album when only the current one remains' do
      create_album('9790000000010', missing: 1)

      assert_nil OriginalSongQueue.new.jan_code_after('9790000000010')
    end

    test 'leaves out albums registered while a retrieval is running' do
      started_at = Time.current
      create_album('9790000000010', missing: 1, created_at: started_at - 1.hour)
      create_album('9790000000020', missing: 3, created_at: started_at + 1.second)

      queue = OriginalSongQueue.new(registered_before: started_at)

      assert_equal 1, queue.albums_count
      assert_equal 1, queue.tracks_count
      assert_equal %w[9790000000010], queue.first(6).map(&:jan_code)
    end

    test 'is ready with every album unless a bulk retrieval is running' do
      started_at = 1.hour.ago
      create_album('9790000000010', missing: 1, created_at: started_at - 1.hour)
      create_album('9790000000020', missing: 1, created_at: started_at + 1.minute)
      other_run = { 'action_key' => 'set_circles', 'enqueued_at' => started_at.iso8601 }
      bulk_run = { 'action_key' => 'bulk_retrieval', 'enqueued_at' => started_at.iso8601 }

      assert_equal 2, OriginalSongQueue.ready(active_runs: []).albums_count
      assert_equal 2, OriginalSongQueue.ready(active_runs: [other_run]).albums_count
      assert_equal %w[9790000000010], OriginalSongQueue.ready(active_runs: [other_run, bulk_run]).first(6).map(&:jan_code)
    end

    private

    def create_album(jan_code, missing:, assigned: 0, created_at: Time.current)
      album = Album.create!(jan_code:, created_at:)
      missing.times { |index| Track.create!(jan_code:, isrc: "M#{jan_code}#{index}") }
      assigned.times { |index| Track.create!(jan_code:, isrc: "A#{jan_code}#{index}").original_songs << @original_song }
      album
    end
  end
end
