# frozen_string_literal: true

require 'test_helper'

module Admin
  class ActionRunMonitorTest < ActiveSupport::TestCase
    include AdminActionRuns

    setup do
      @job_states = {}
      @now = Time.zone.local(2026, 12, 7, 12, 0, 0)
      travel_to @now
    end

    { 'missing' => nil, 'failed' => :failed, 'finished' => :finished }.each do |label, job_state|
      Admin::ActionRun::ACTIVE_STATUSES.each do |status|
        test "marks a #{status} run as interrupted when its job is #{label}" do
          run = create_run(job_state:, status:, age: 10.seconds)

          refreshed = monitor.refresh(run)

          assert_equal 'error', refreshed.fetch('status')
          assert_equal 'error', refreshed.fetch('result_status')
          assert_includes refreshed.fetch('result_message'), '途中で止まりました'
          assert_predicate refreshed.fetch('completed_at'), :present?
          assert_equal refreshed, Admin::ActionRun.find!(run.fetch('id'))
        end
      end

      test "does not list a run as active when its job is #{label}" do
        run = create_run(job_state:, age: 10.seconds)

        assert_empty monitor.active
        assert_equal 'error', Admin::ActionRun.find!(run.fetch('id')).fetch('status')
      end

      test "leaves a run registered within ten seconds untouched even when its job is #{label}" do
        run = create_run(job_state:, age: 9.seconds)

        assert_equal run, monitor.refresh(run)
        assert_equal [run.merge('job_state' => 'waiting')], monitor.active
        assert_equal run, Admin::ActionRun.find!(run.fetch('id'))
      end
    end

    { claimed: 'running', waiting: 'waiting', blocked: 'blocked' }.each do |job_state, displayed|
      test "keeps a run active for hours while its job is #{job_state}" do
        run = create_run(job_state:, status: job_state == :claimed ? 'processing' : 'queued', age: 11.hours)

        assert_equal run, monitor.refresh(run)
        assert_equal [run.merge('job_state' => displayed)], monitor.active
        assert_equal run, Admin::ActionRun.find!(run.fetch('id'))
      end

      test "reports a stopped worker without failing a run whose job is #{job_state}" do
        run = create_run(job_state:, age: 1.hour)
        stopped_monitor = monitor(last_worker_heartbeat_at: @now - 5.minutes - 1.second)

        assert_equal run, stopped_monitor.refresh(run)
        assert_equal [run.merge('job_state' => 'worker_stopped')], stopped_monitor.active
        assert_equal run, Admin::ActionRun.find!(run.fetch('id'))
      end
    end

    test 'treats workers as alive only when one sent a heartbeat within five minutes' do
      assert_predicate monitor(last_worker_heartbeat_at: @now - 5.minutes), :worker_alive?
      assert_not_predicate monitor(last_worker_heartbeat_at: @now - 5.minutes - 1.second), :worker_alive?
      assert_not_predicate monitor(last_worker_heartbeat_at: nil), :worker_alive?
    end

    test 'does not overwrite a run that completed after it was loaded' do
      stale_run = create_run(job_state: :finished, status: 'processing', age: 1.minute)
      Admin::ActionRun.complete!(stale_run.fetch('id'), Admin::ActionResult.new(status: :success, message: '完了しました'))

      refreshed = monitor.refresh(stale_run)

      assert_equal 'completed', refreshed.fetch('status')
      assert_equal '完了しました', refreshed.fetch('result_message')
      assert_equal 'completed', Admin::ActionRun.find!(stale_run.fetch('id')).fetch('status')
    end

    test 'returns finished runs as they are and does not list them as active' do
      %w[completed error].each do |status|
        run = create_run(job_state: nil, status:, age: 1.hour)

        assert_equal run, monitor.refresh(run)
        assert_empty monitor.active
      end
    end

    test 'neither fails nor lists a run that is not linked to a job' do
      run = create_run(job_id: nil, status: 'processing', age: 1.hour)

      assert_equal run, monitor.refresh(run)
      assert_empty monitor.active
    end

    test 'lists active runs from the most recently registered' do
      older = create_run(job_state: :claimed, age: 2.minutes)
      newest = create_run(job_state: :blocked, age: 1.minute)
      oldest = create_run(job_state: :waiting, age: 3.minutes)

      assert_equal [newest, older, oldest].pluck('id'), monitor.active.pluck('id')
    end

    test 'returns the latest run of the action regardless of its status' do
      create_run(job_state: :finished, status: 'completed', age: 4.minutes)
      failed = create_run(job_state: :finished, status: 'error', age: 3.minutes)
      create_run(resource_key: 'tracks', job_state: :claimed, age: 1.minute)
      create_run(action_key: 'set_circles', job_state: :claimed, age: 1.minute)

      assert_equal failed, latest_run

      succeeded = create_run(job_state: :finished, status: 'completed', age: 40.seconds)

      assert_equal succeeded, latest_run

      running = create_run(job_state: :claimed, age: 30.seconds)

      assert_equal running, latest_run
    end

    test 'returns the latest run as failed when it was interrupted' do
      create_run(job_state: :failed, status: 'processing', age: 1.minute)

      assert_equal 'error', latest_run.fetch('status')
    end

    test 'returns nil as the latest run of an action that has never run' do
      create_run(action_key: 'set_circles', job_state: :claimed, age: 1.minute)

      assert_nil latest_run
    end

    test 'returns empty results and logs what is unavailable when Redis is unreachable' do
      run = create_run(job_state: :failed, age: 1.minute)

      log = capture_log do
        with_unreachable_redis do
          assert_empty monitor.active
          assert_nil latest_run
          assert_equal run, monitor.refresh(run)
        end
      end

      assert_equal 3, log.scan('Redis から実行記録を取得できません: Redis::CannotConnectError').size
    end

    test 'returns empty results without failing runs and logs what is unavailable when Solid Queue is unreachable' do
      run = create_run(job_state: :claimed, age: 1.minute)
      unreachable_monitor = Admin::ActionRunMonitor.new(job_source: UnreachableJobSource.new)

      log = capture_log do
        assert_empty unreachable_monitor.active
        assert_equal run, unreachable_monitor.refresh(run)
        assert_not_predicate unreachable_monitor, :worker_alive?
      end

      assert_equal run, Admin::ActionRun.find!(run.fetch('id'))
      assert_equal 2, log.scan('Solid Queue からジョブの状態を取得できません: ActiveRecord::ConnectionNotEstablished').size
      assert_equal 1, log.scan('Solid Queue からワーカーの稼働状況を取得できません: ActiveRecord::ConnectionNotEstablished').size
    end

    test 'does not judge runs by Solid Queue when jobs are enqueued to another adapter' do
      run = create_run(job_state: nil, age: 1.hour)
      default_monitor = Admin::ActionRunMonitor.new

      assert_equal run, default_monitor.refresh(run)
      assert_empty default_monitor.active
      assert_not_predicate default_monitor, :worker_alive?
    end

    class UnreachableJobSource
      def states(_job_ids)
        raise ActiveRecord::ConnectionNotEstablished, 'connection refused'
      end

      def last_worker_heartbeat_at
        raise ActiveRecord::ConnectionNotEstablished, 'connection refused'
      end
    end

    private

    def monitor(last_worker_heartbeat_at: @now)
      Admin::ActionRunMonitor.new(job_source: FakeActionJobSource.new(@job_states, last_worker_heartbeat_at:))
    end

    def latest_run
      monitor.latest(resource_key: 'albums', action_key: 'bulk_retrieval')
    end

    def create_run(age:, job_state: nil, status: 'queued', job_id: SecureRandom.uuid, **attributes)
      run_id = SecureRandom.uuid
      @job_states[job_id] = job_state if job_state
      travel_to @now - age
      Admin::ActionRun.create!(
        run_id:,
        job_id:,
        resource_key: 'albums',
        action_key: 'bulk_retrieval',
        action_label: '一括取得',
        redirect_path: '/admin/albums',
        **attributes
      )
      travel_to @now
      Admin::ActionRun.update!(run_id, status:)
      Admin::ActionRun.find!(run_id)
    end

    def with_unreachable_redis
      original = RedisPool.method(:get)
      RedisPool.define_singleton_method(:get) { Redis.new(host: '127.0.0.1', port: 1, reconnect_attempts: 0) }
      yield
    ensure
      RedisPool.define_singleton_method(:get, original)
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
