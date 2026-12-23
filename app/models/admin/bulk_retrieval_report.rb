# frozen_string_literal: true

module Admin
  class BulkRetrievalReport
    STEPS = BulkRetrievalTracker::STEPS
    QUIET_AFTER = 60

    attr_reader :data, :steps, :done, :now, :started_at, :ended_at, :heartbeat, :updated_at

    def initialize(run, heartbeat: nil, now: Time.current)
      @run = run
      @data = run.fetch('bulk', {})
      @step = run.fetch('step_progress', {})
      # 配信日取得を追加する前に始まったジョブは7工程のまま表示する。
      @steps = run['total'].to_i.positive? ? STEPS.first(run['total'].to_i) : STEPS
      @done = run['current'].to_i.clamp(0, steps.size)
      @now = now
      @heartbeat = heartbeat
      @started_at = timestamp('started_at')
      @ended_at = timestamp('completed_at')
      @updated_at = [timestamp('updated_at'), added_at].compact.max
    end

    def running? = @run['status'] == 'processing' && done < steps.size
    def legacy? = data.empty?
    def next_step = steps[done + 1]

    def state(index)
      return :skipped if index.zero? && data['spotify_skip_reason'].present?
      return :done if index < done
      return :failed if index == done && @run['status'] == 'error' && started_at
      return :running if index == done && running?

      :pending
    end

    def elapsed
      (ended_at || now) - started_at if started_at
    end

    def step_elapsed(index)
      boundaries = data.fetch('boundaries', [])
      start = boundaries[index]
      finish = boundaries[index + 1] || (ended_at || now).to_f
      finish - start if start
    end

    def added_at
      Time.zone.at(data['added_at']) if data['added_at']
    end

    def idle_seconds
      now - (updated_at || started_at) if updated_at || started_at
    end

    def quiet? = running? && idle_seconds.to_i >= QUIET_AFTER
    def heartbeat_late? = heartbeat && now - heartbeat >= ActionRunMonitor::WORKER_ALIVE_THRESHOLD
    def retry_seconds = (data['retry_at'].to_f - now.to_f).ceil
    def waiting? = running? && retry_seconds.positive?
    def remaining = [@step['total'].to_i - @step['current'].to_i, 0].max

    # 年ごとの収録数や API の応答時間には差がある。待機中・停滞中は予測を出さない。
    def seconds_per_item
      return unless running? && !waiting? && !quiet? && !heartbeat_late?

      samples = data['samples']
      return if samples.blank?

      count, start = samples.first
      latest_count, finish = samples.last
      sampled = finish - start
      processed = latest_count - count
      sampled / processed if sampled >= 5 && processed >= 2
    end

    def estimate
      seconds = seconds_per_item
      return unless seconds && remaining.positive?

      count, measured_at = data['samples'].last
      finish = Time.zone.at(measured_at + (seconds * (@step['total'] - count)))
      finish if finish > now
    end

    def additions
      return data.fetch('additions') unless legacy?
      return {} unless started_at

      # 旧ジョブには実行別の記録がない。時刻は秒精度なので終了秒までを参考値として集計する。
      Rails.cache.fetch(['bulk-additions', @run['id'], @run['completed_at']], expires_in: ended_at ? 1.hour : 5.seconds) do
        window = started_at...(ended_at ? ended_at + 1.second : now)
        models = [Album, Track, CirclesAlbum] + StreamingService.all.flat_map { [it.album_class, it.track_class] }
        models.to_h { |model| [model.table_name, model.unscoped.where(created_at: window).count] }
      end
    end

    private

    def timestamp(key)
      Time.zone.parse(@run[key]) if @run[key]
    end
  end
end
