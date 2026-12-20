# frozen_string_literal: true

require 'test_helper'

module Admin
  # Solid Queue の本物の表とモデルで、ジョブの状態の読み取りを確かめる。
  # 表はテストのトランザクションの中で作るため、終わればロールバックで消える。
  class ActionRunMonitorSolidQueueTest < ActiveSupport::TestCase
    include AdminActionRuns

    setup do
      ActiveRecord::Migration.suppress_messages { load Rails.root.join('db/queue_schema.rb') }
      @source = Admin::ActionRunMonitor::SolidQueueJobs.new
    end

    test 'distinguishes waiting, blocked, claimed, finished, and missing jobs' do
      first = enqueue_job
      second = enqueue_job

      assert_equal({ first.job_id => :waiting, second.job_id => :blocked }, states(first, second))

      execution = claim_job

      assert_equal({ first.job_id => :claimed, second.job_id => :blocked }, states(first, second))

      execution.send(:finished)

      assert_equal({ first.job_id => :finished, second.job_id => :waiting }, states(first, second))
      assert_empty @source.states([SecureRandom.uuid])
    end

    test 'interrupts only the run claimed by a killed worker once Solid Queue prunes it' do
      worker = register_worker
      interrupted = enqueue_job
      blocked = enqueue_job
      claim_job(worker)
      interrupted_run = create_run(interrupted, status: 'processing')
      blocked_run = create_run(blocked, status: 'queued')
      monitor = Admin::ActionRunMonitor.new(job_source: @source)

      assert_equal 'processing', monitor.refresh(interrupted_run).fetch('status')

      worker.update!(last_heartbeat_at: 6.minutes.ago)

      assert_equal worker.reload.last_heartbeat_at, monitor.heartbeat_for(interrupted.job_id)
      assert_nil monitor.heartbeat_for(blocked.job_id)
      assert_not_predicate monitor, :worker_alive?
      assert_equal 'processing', monitor.refresh(interrupted_run).fetch('status')

      register_worker
      SolidQueue::Process.prune

      assert_predicate monitor, :worker_alive?
      assert_equal({ interrupted.job_id => :failed, blocked.job_id => :waiting }, states(interrupted, blocked))
      assert_equal 'error', monitor.refresh(interrupted_run).fetch('status')
      assert_equal 'queued', monitor.refresh(blocked_run).fetch('status')
    end

    test 'ignores heartbeats from dispatchers and supervisors' do
      register_process('Supervisor(fork)')
      register_process('Dispatcher')

      assert_nil @source.last_worker_heartbeat_at

      worker = register_worker

      assert_equal worker.reload.last_heartbeat_at, @source.last_worker_heartbeat_at
    end

    private

    def enqueue_job
      job = Admin::ActionJob.new(run_id: SecureRandom.uuid, resource_key: 'albums', action_key: 'bulk_retrieval', fields: {})
      SolidQueue::Job.enqueue(job)
      job
    end

    def claim_job(worker = register_worker)
      SolidQueue::ReadyExecution.claim('*', 1, worker.id).first
    end

    def register_worker
      register_process('Worker')
    end

    def register_process(kind)
      SolidQueue::Process.register(kind:, name: "#{kind}-#{SecureRandom.hex(4)}", pid: 1, hostname: 'test', metadata: {})
    end

    def states(*jobs)
      @source.states(jobs.map(&:job_id))
    end

    def create_run(job, status:)
      run_id = job.arguments.first.fetch(:run_id)
      travel(-1.minute) do
        Admin::ActionRun.create!(
          run_id:,
          resource_key: 'albums',
          action_key: 'bulk_retrieval',
          action_label: '一括取得',
          redirect_path: '/admin/albums',
          job_id: job.job_id
        )
      end
      Admin::ActionRun.update!(run_id, status:)
      Admin::ActionRun.find!(run_id)
    end
  end
end
