# frozen_string_literal: true

module Admin
  # 管理ジョブは ParallelRunner を逐次実行するため、同じスレッドの保存だけを集計できる。
  class BulkRetrievalTracker
    STEPS = [
      'Spotify アルバム', 'Apple Music アルバムとトラック',
      'YouTube Music アルバム', 'YouTube Music トラック',
      'LINE MUSIC アルバム', 'LINE MUSIC トラック', 'サークル設定', 'YouTube Music 配信日'
    ].freeze
    TABLES = (%w[albums tracks circles_albums] + StreamingService.all.flat_map { [it.albums_resource, it.tracks_resource] }).freeze

    def self.current
      ActionProgress.current&.bulk
    end

    def initialize(&publish)
      @publish = publish
      @boundaries = [Time.current.to_f]
      @samples = [[0, @boundaries.first]]
      @additions = Hash.new(0)
      @retries = 0
      @skipped_years = []
      @last_published_at = 0
    end

    def advance
      @boundaries << Time.current.to_f
      @samples = [[0, @boundaries.last]]
      @retry_at = nil
    end

    def update(current:, reset:)
      now = Time.current.to_f
      @samples = [[0, now]] if reset
      # 同じ年のページ通知と短時間に集中した通知で、処理速度が大きく振れないようにする。
      count, measured_at = @samples.last
      if current > count && now - measured_at >= 1
        @samples << [current, now]
        @samples.shift if @samples.length > 6
      end
      @retry_at = nil
    end

    def created(table)
      return unless TABLES.include?(table)

      @additions[table] += 1
      @added_at = Time.current.to_f
      # 一度に数十曲保存されても、画面の更新間隔より頻繁に Redis に書かない。
      return if @added_at - @last_published_at < 1

      @last_published_at = @added_at
      publish
    end

    def retry_in(seconds, reason)
      @retries += 1
      @retry_at = Time.current.to_f + seconds
      @reason = reason
      publish
    end

    def skipped_year(year)
      @skipped_years << year
    end

    def youtube_results(stats)
      @youtube = stats.slice(:acquired_albums, :not_found_albums, :errors)
    end

    def snapshot
      {
        boundaries: @boundaries.dup, samples: @samples.dup,
        additions: @additions.dup, added_at: @added_at,
        retries: @retries, retry_at: @retry_at, reason: @reason,
        skipped_years: @skipped_years.dup, youtube: @youtube
      }
    end

    private

    # 保存後の通知障害でアルバムの取得まで失敗させない。次の通常の進捗通知で累計を再送する。
    def publish
      @publish.call(snapshot)
    rescue *ActionRunMonitor::REDIS_ERRORS => e
      Rails.logger.error("[BulkRetrievalTracker] 追加件数・待機状況を送信できません: #{e.class} - #{e.message}")
    end
  end
end
