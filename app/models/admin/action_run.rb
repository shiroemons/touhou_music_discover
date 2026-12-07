# frozen_string_literal: true

module Admin
  class ActionRun
    TTL = 12.hours
    KEY_PREFIX = 'admin:action_runs'
    INDEX_KEY = "#{KEY_PREFIX}:index".freeze
    INDEX_LIMIT = 50
    ACTIVE_STATUSES = %w[queued processing].freeze

    class NotFound < StandardError; end

    class << self
      # テストは開発環境と同じ Redis を使うため、一覧だけは別のキーに分けられるようにする
      attr_writer :index_key

      def index_key
        @index_key || INDEX_KEY
      end

      def active_status?(status)
        ACTIVE_STATUSES.include?(status.to_s)
      end

      # job_id は登録の時点で渡す。後から書き足すと、先に動き出したジョブの更新を上書きしてしまう
      # rubocop:disable-next Metrics/ParameterLists -- 引数は実行記録の項目そのもので、まとめると必須項目の抜けに気づけなくなる
      def create!(run_id:, resource_key:, action_key:, action_label:, redirect_path:, job_id: nil, run_path: nil)
        enqueued_at = Time.current
        write(
          run_id,
          {
            'id' => run_id,
            'job_id' => job_id,
            'resource_key' => resource_key,
            'action_key' => action_key,
            'action_label' => action_label,
            'redirect_path' => redirect_path,
            'run_path' => run_path,
            'status' => 'queued',
            'current' => 0,
            'total' => 0,
            'message' => I18n.t('admin.actions.progress.queued'),
            'result_message' => nil,
            'result_status' => nil,
            'enqueued_at' => enqueued_at.iso8601,
            'started_at' => nil,
            'completed_at' => nil
          }
        )
        add_to_index(run_id, enqueued_at)
      end

      # 登録の新しい順。一覧には期限がないため、期限切れで本体が消えた ID は飛ばす
      def recent
        run_ids = redis.zrange(index_key, 0, -1, rev: true)
        return [] if run_ids.empty?

        redis.mget(*run_ids.map { key(it) }).compact.map { JSON.parse(it) }
      end

      def start!(run_id)
        update!(
          run_id,
          status: 'processing',
          message: I18n.t('admin.actions.progress.started'),
          started_at: Time.current.iso8601
        )
      end

      def find!(run_id)
        raw = redis.get(key(run_id))
        raise NotFound, "Admin action run not found: #{run_id}" if raw.blank?

        JSON.parse(raw)
      end

      def update!(run_id, attrs)
        data = find!(run_id).merge(stringify_attrs(attrs))
        write(run_id, data)
      end

      def complete!(run_id, result)
        status = result.status.to_sym == :error ? 'error' : 'completed'
        update!(
          run_id,
          status:,
          current: completion_current(run_id, result),
          message: result.message,
          result_message: result.message,
          result_status: result.status.to_s,
          completed_at: Time.current.iso8601
        )
      end

      def fail!(run_id, error)
        update!(
          run_id,
          status: 'error',
          message: error.message,
          result_message: error.message,
          result_status: 'error',
          completed_at: Time.current.iso8601
        )
      end

      private

      def completion_current(run_id, result)
        data = find!(run_id)
        return data['current'].to_i if result.status.to_sym == :error

        total = data['total'].to_i
        total.positive? ? total : data['current'].to_i
      end

      def stringify_attrs(attrs)
        attrs.compact.transform_keys(&:to_s)
      end

      def write(run_id, data)
        redis.set(key(run_id), data.to_json, ex: TTL.to_i)
      end

      def add_to_index(run_id, enqueued_at)
        redis.multi do |transaction|
          transaction.zadd(index_key, enqueued_at.to_f, run_id)
          transaction.zremrangebyrank(index_key, 0, -(INDEX_LIMIT + 1))
        end
      end

      def key(run_id)
        "#{KEY_PREFIX}:#{run_id}"
      end

      def redis
        RedisPool.get
      end
    end
  end
end
