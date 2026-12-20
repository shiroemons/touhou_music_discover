# frozen_string_literal: true

# テストは開発環境と同じ Redis を使う。一覧を分けないと、テストの実行記録が開発中の管理画面に並び、
# 最新50件の枠から本物の実行を追い出してしまう。
Admin::ActionRun.index_key = "#{Admin::ActionRun::INDEX_KEY}:test"

# テスト環境には Solid Queue の表がないため、Admin::ActionRunMonitor の取得元をこれに差し替える。
# states は { job_id => :waiting / :claimed / :blocked / :failed / :finished }。
class FakeActionJobSource
  attr_reader :last_worker_heartbeat_at

  def initialize(states = {}, last_worker_heartbeat_at: Time.current)
    @states = states
    @last_worker_heartbeat_at = last_worker_heartbeat_at
  end

  def states(job_ids)
    @states.slice(*job_ids)
  end

  def heartbeat_for(job_id)
    last_worker_heartbeat_at if @states[job_id] == :claimed
  end
end

# 実行の一覧や監視を使うテストで include する。
# 一覧をテストごとに分けないと、並列に動く別のテストの監視が、こちらの実行を「ジョブなし」とみなして失敗に書き換える。
module AdminActionRuns
  extend ActiveSupport::Concern

  included do
    setup do
      @shared_action_run_index_key = Admin::ActionRun.index_key
      Admin::ActionRun.index_key = "#{@shared_action_run_index_key}:#{SecureRandom.uuid}"
    end

    teardown do
      run_ids = RedisPool.get.zrange(Admin::ActionRun.index_key, 0, -1)
      RedisPool.get.del(Admin::ActionRun.index_key, *run_ids.map { "#{Admin::ActionRun::KEY_PREFIX}:#{it}" })
      Admin::ActionRun.index_key = @shared_action_run_index_key
    end
  end

  def with_unreachable_redis
    original = RedisPool.method(:get)
    RedisPool.define_singleton_method(:get) { Redis.new(host: '127.0.0.1', port: 1, reconnect_attempts: 0) }
    yield
  ensure
    RedisPool.define_singleton_method(:get, original)
  end

  def with_action_job_source(source)
    Admin::ActionRunMonitor.job_source = source
    yield
  ensure
    Admin::ActionRunMonitor.job_source = nil
  end
end
