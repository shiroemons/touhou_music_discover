# frozen_string_literal: true

require 'test_helper'

module Admin
  class BulkRetrievalReportTest < ActiveSupport::TestCase
    test 'ページの通知によって次の工程の予測を先送りせず、対象の切り替えで再計測する' do
      freeze_time
      tracker = BulkRetrievalTracker.new
      travel 20.seconds
      tracker.update(current: 4, reset: false)
      finish = report(tracker).estimate

      assert_equal 30.seconds.from_now, finish

      travel 10.seconds
      tracker.update(current: 4, reset: false)

      assert_equal finish, report(tracker).estimate
      assert_nil report(tracker, heartbeat: 6.minutes.ago).estimate

      tracker.update(current: 0, reset: true)

      assert_nil report(tracker).estimate
    end

    test '旧ジョブの参考値は実行の開始前と終了後の追加を含めない' do
      Album.create!(jan_code: '9700000000001', created_at: 10.minutes.ago)
      Album.create!(jan_code: '9700000000002', created_at: 5.minutes.ago)
      Album.create!(jan_code: '9700000000003')
      run = { 'id' => SecureRandom.uuid, 'started_at' => 9.minutes.ago.iso8601, 'completed_at' => 1.minute.ago.iso8601 }
      result = BulkRetrievalReport.new(run)

      assert_predicate result, :legacy?
      assert_equal 1, result.additions.fetch('albums')
    end

    private

    def report(tracker, heartbeat: Time.current)
      run = {
        'status' => 'processing', 'updated_at' => Time.current.iso8601,
        'step_progress' => { 'current' => 4, 'total' => 10 },
        'bulk' => tracker.snapshot.stringify_keys
      }
      BulkRetrievalReport.new(run, heartbeat:)
    end
  end
end
