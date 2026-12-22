# frozen_string_literal: true

module Spotify
  # カタログの HTTP 試行回数を日本時間の日付で集計する。Spotify 側の残量とは別に、
  # 設定した場合だけこのアプリの上限を適用する。
  class CatalogQuota
    class Blocked < SpotifyApi::Error; end

    KEY_PREFIX = "spotify:#{Rails.env}:catalog:requests".freeze
    RESERVE = <<~LUA
      local limit = tonumber(ARGV[1])
      if limit > 0 and tonumber(redis.call('get', KEYS[1]) or '0') >= limit then return 0 end
      local count = redis.call('incr', KEYS[1])
      if count == 1 then redis.call('expire', KEYS[1], 172800) end
      return count
    LUA

    # Faraday の再試行の内側で計測し、プレイリストの編集や認証は対象に含めない。
    class Meter < Faraday::Middleware
      def on_request(env)
        return unless env.method == :get && env.url.path.match?(%r{\A/v1/(search|albums|tracks|audio-features)(/|\z)})

        CatalogQuota.new.reserve!
      end
    end

    attr_reader :limit, :key

    def initialize(now: Time.current, limit: ENV.fetch('SPOTIFY_CATALOG_DAILY_LIMIT', '0'))
      @limit = Integer(limit)
      raise ArgumentError, 'SPOTIFY_CATALOG_DAILY_LIMITは0以上にしてください' if @limit.negative?

      date = now.in_time_zone(SpotifyRateLimit::DISPLAY_TIME_ZONE).to_date
      @key = "#{KEY_PREFIX}:#{date}"
    end

    def used
      RedisPool.get.get(key).to_i
    end

    def blocked_message
      cooldown || (daily_message if limit.positive? && used >= limit)
    end

    def reserve!
      reason = cooldown
      raise Blocked, reason if reason

      count = RedisPool.get.eval(RESERVE, keys: [key], argv: [limit])
      raise Blocked, daily_message if count.zero?

      count
    end

    private

    def cooldown
      status = SpotifyRateLimit.current
      "Spotify API の制限中です。#{status.expires_at_jst.strftime('%Y-%m-%d %H:%M:%S')}（日本時間）以降に再実行してください。" if status
    end

    def daily_message
      "Spotify カタログの本日の上限（#{limit}回）に達しました。日本時間の翌日以降に再実行してください。"
    end
  end
end
