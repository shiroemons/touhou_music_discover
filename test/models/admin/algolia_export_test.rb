# frozen_string_literal: true

require 'test_helper'

module Admin
  class AlgoliaExportTest < ActiveSupport::TestCase
    include AdminHomeScenarios

    test 'waits for Touhou albums whose tracks all got original songs after the last record' do
      AlgoliaExport.new.record!(at: 2.days.ago)
      register_finished_album('9795000000010', assigned_at: 3.days.ago)
      register_finished_album('9795000000020', assigned_at: 1.day.ago, tracks: 2)
      register_album('9795000000030')
      register_finished_album('9795000000040', assigned_at: 1.day.ago).update!(is_touhou: false)
      register_album('9795000000050', tracks: 2).tracks.first.original_songs << create_admin_original_song('EXPORT-PARTIAL')

      assert_equal %w[9795000000020], AlgoliaExport.new.pending_jans
    end

    test 'looks back thirty days while nothing is recorded' do
      register_finished_album('9795000000010', assigned_at: 31.days.ago)
      register_finished_album('9795000000020', assigned_at: 29.days.ago)
      export = AlgoliaExport.new

      assert_nil export.recorded_at
      assert_equal %w[9795000000020], export.pending_jans
    end

    test 'keeps albums assigned after the command was shown' do
      register_finished_album('9795000000010', assigned_at: 10.minutes.ago)
      shown = travel_to(5.minutes.ago) { AlgoliaExport.new }
      register_finished_album('9795000000020', assigned_at: 1.minute.ago)

      AlgoliaExport.new.record!(at: shown.checked_at)

      assert_equal %w[9795000000020], AlgoliaExport.new.pending_jans
    end

    test 'never moves the record back or into the future' do
      newer = 1.hour.ago
      AlgoliaExport.new.record!(at: newer)
      AlgoliaExport.new.record!(at: 1.day.ago)

      assert_in_delta newer, AlgoliaExport.new.recorded_at, 0.001
      assert_raises(ArgumentError) { AlgoliaExport.new.record!(at: 1.minute.from_now) }
    end

    test 'keeps the record without an expiration' do
      AlgoliaExport.new.record!(at: Time.current)

      assert_equal(-1, RedisPool.get.ttl(AlgoliaExport.redis_key))
    end

    test 'lists the JAN codes in the command and switches to a full export when there are too many' do
      register_finished_album('9795000000010')
      register_finished_album('9795000000020')

      assert_equal 'JAN_CODES=9795000000020,9795000000010 devbox run export:for_algolia', AlgoliaExport.new.command

      export = AlgoliaExport.new
      export.define_singleton_method(:pending_jans) { Array.new(AlgoliaExport::JAN_CODES_LIMIT + 1, &:to_s) }

      assert_equal 'FULL_EXPORT=1 devbox run export:for_algolia', export.command
    end

    test 'escapes JAN codes that the shell would interpret' do
      register_finished_album('979;rm')

      assert_equal 'JAN_CODES=979\;rm devbox run export:for_algolia', AlgoliaExport.new.command
    end
  end
end
