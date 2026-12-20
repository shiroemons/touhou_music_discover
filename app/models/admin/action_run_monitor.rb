# frozen_string_literal: true

module Admin
  # 実行記録（Redis）を Solid Queue のジョブと突き合わせる。
  # ワーカーが強制終了するとジョブは終わりを書き残せず、記録だけでは実行中のまま止まって見えるため。
  # 経過時間では判定しない。一括取得には、正常でも何分も進捗が出ない段がある。
  class ActionRunMonitor
    # 記録を作ってからジョブを積むまでの間は、ジョブがなくても異常ではない
    ENQUEUE_GRACE = 10.seconds
    WORKER_ALIVE_THRESHOLD = 5.minutes
    STOPPED_JOB_STATES = %i[missing failed finished].freeze
    REDIS_ERRORS = [Redis::BaseError, ConnectionPool::TimeoutError].freeze

    class Interrupted < StandardError; end

    # ジョブの取得元。差し替える場合も、この2つのメソッドを持たせる
    class SolidQueueJobs
      # { job_id => 状態 }。ジョブがない job_id は含めない。
      # 表ごとに分けて読むと、移動中のジョブがどの表にもない瞬間を見てしまうため、1つの SQL で読む。
      def states(job_ids)
        SolidQueue::Job
          .where(active_job_id: job_ids)
          .left_outer_joins(:failed_execution, :claimed_execution, :blocked_execution)
          .order(:id)
          .pluck(
            :active_job_id,
            :finished_at,
            SolidQueue::FailedExecution.arel_table[:id],
            SolidQueue::ClaimedExecution.arel_table[:id],
            SolidQueue::BlockedExecution.arel_table[:id]
          )
          .to_h { |job_id, finished_at, failed_id, claimed_id, blocked_id| [job_id, state(finished_at, failed_id, claimed_id, blocked_id)] }
      end

      def last_worker_heartbeat_at
        SolidQueue::Process.where(kind: 'Worker').maximum(:last_heartbeat_at)
      end

      def heartbeat_for(job_id)
        jobs = SolidQueue::Job.where(active_job_id: job_id).select(:id)
        workers = SolidQueue::ClaimedExecution.where(job_id: jobs).select(:process_id)
        SolidQueue::Process.where(kind: 'Worker', id: workers).maximum(:last_heartbeat_at)
      end

      private

      def state(finished_at, failed_id, claimed_id, blocked_id)
        if finished_at
          :finished
        elsif failed_id
          :failed
        elsif claimed_id
          :claimed
        elsif blocked_id
          :blocked
        else
          :waiting
        end
      end
    end

    class << self
      attr_writer :job_source

      # ほかのアダプターのジョブは Solid Queue の表にないため、問い合わせると全部「ジョブなし」になってしまう
      def job_source
        @job_source || (SolidQueueJobs.new if Admin::ActionJob.queue_adapter_name == 'solid_queue')
      end
    end

    def initialize(job_source: self.class.job_source)
      @job_source = job_source
    end

    # ジョブが残っている実行だけを、登録の新しい順で返す。
    # 実行記録に 'job_state'（running / waiting / blocked / worker_stopped）を足した Hash になる。
    def active
      with_redis([]) do
        runs = Admin::ActionRun.recent.select { active?(it) && it['job_id'].present? }
        states = job_states(runs)
        next [] if states.blank?

        active_runs = runs.map { settle(it, states.fetch(it['id'])) }.select { active?(it) }
        worker_alive = active_runs.any? && worker_alive?
        active_runs.map { it.merge('job_state' => display_state(states.fetch(it['id']), worker_alive)) }
      end
    end

    def latest(resource_key:, action_key:)
      with_redis(nil) do
        run = Admin::ActionRun.recent.find { it['resource_key'] == resource_key && it['action_key'] == action_key }
        run && refresh(run)
      end
    end

    # ジョブがもう動かないのに実行中のままの記録を、失敗に直して返す
    def refresh(run)
      return run if !active?(run) || run['job_id'].blank?

      with_redis(run) do
        states = job_states([run])
        states.blank? ? run : settle(run, states.fetch(run['id']))
      end
    end

    def worker_alive?
      heartbeat_at = with_job_source('ワーカーの稼働状況', &:last_worker_heartbeat_at)
      heartbeat_at.present? && heartbeat_at >= WORKER_ALIVE_THRESHOLD.ago
    end

    def heartbeat_for(job_id)
      return if job_id.blank?

      with_job_source('実行中のワーカー') { it.heartbeat_for(job_id) }
    end

    private

    def active?(run)
      Admin::ActionRun.active_status?(run['status'])
    end

    # { run_id => 状態 }。ジョブの状態を確かめられないときは nil
    def job_states(runs)
      return {} if runs.empty?

      states = with_job_source('ジョブの状態') { it.states(runs.pluck('job_id')) }
      states && runs.to_h { |run| [run['id'], states.fetch(run['job_id'], :missing)] }
    end

    def settle(run, job_state)
      return run unless STOPPED_JOB_STATES.include?(job_state)

      # ジョブは結果を Redis に書いてから終わる。ここで読み直さないと、たった今完了した実行を失敗で上書きする
      current_run = Admin::ActionRun.find!(run['id'])
      return current_run if !active?(current_run) || Time.zone.parse(current_run['enqueued_at']) > ENQUEUE_GRACE.ago

      Rails.logger.warn("[Admin::ActionRunMonitor] #{run['action_key']} (run #{run['id']}, job #{run['job_id']}) was interrupted: job is #{job_state}")
      Admin::ActionRun.fail!(run['id'], Interrupted.new(I18n.t('admin.actions.progress.interrupted')))
      Admin::ActionRun.find!(run['id'])
    rescue Admin::ActionRun::NotFound
      run
    end

    def display_state(job_state, worker_alive)
      return 'worker_stopped' unless worker_alive

      case job_state
      when :claimed then 'running'
      when :blocked then 'blocked'
      else 'waiting'
      end
    end

    # ナビにも使うため、Redis や Solid Queue の DB に届かなくても管理画面は表示できるようにする
    def with_redis(fallback)
      yield
    rescue *REDIS_ERRORS => e
      Rails.logger.error("[Admin::ActionRunMonitor] Redis から実行記録を取得できません: #{e.class} - #{e.message}")
      fallback
    end

    def with_job_source(subject)
      @job_source && yield(@job_source)
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[Admin::ActionRunMonitor] Solid Queue から#{subject}を取得できません: #{e.class} - #{e.message}")
      nil
    end
  end
end
