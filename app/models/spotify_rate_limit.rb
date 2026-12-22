# frozen_string_literal: true

class SpotifyRateLimit
  CACHE_KEY = 'spotify_rate_limit:current'
  CACHE_GRACE_PERIOD = 5.minutes
  DISPLAY_TIME_ZONE = 'Asia/Tokyo'

  # 開発環境の Rails.cache はプロセスごとに異なる。管理画面、worker、CLI で
  # 同じ停止期限を参照し、遅れて届いた短い制限で長い制限を解除しない。
  class SharedStore
    WRITE = <<~LUA
      local old = redis.call('get', KEYS[1])
      if old and cjson.decode(old).until_ms >= tonumber(ARGV[1]) then return 0 end
      return redis.call('set', KEYS[1], ARGV[2], 'EX', ARGV[3])
    LUA

    def read(key)
      json = RedisPool.get.get("#{Rails.env}:#{key}")
      JSON.parse(json) if json
    end

    def write(key, payload, expires_in:)
      deadline = (Time.iso8601(payload.fetch(:expires_at)).to_f * 1000).ceil
      RedisPool.get.eval(WRITE, keys: ["#{Rails.env}:#{key}"], argv: [deadline, payload.merge(until_ms: deadline).to_json, expires_in.to_i])
    end
  end

  Status = Data.define(:retry_after, :observed_at, :expires_at, :source) do
    def remaining_seconds(now: Time.current)
      [(expires_at - now).ceil, 0].max
    end

    def retry_after_duration
      SpotifyRateLimit.format_duration(retry_after)
    end

    def observed_at_jst
      observed_at.in_time_zone(SpotifyRateLimit::DISPLAY_TIME_ZONE)
    end

    def expires_at_jst
      expires_at.in_time_zone(SpotifyRateLimit::DISPLAY_TIME_ZONE)
    end
  end

  class << self
    attr_writer :cache_store

    def record!(retry_after:, source: nil, observed_at: Time.current)
      retry_after = retry_after.to_i
      return if retry_after <= 0

      status = Status.new(
        retry_after:,
        observed_at:,
        expires_at: observed_at + retry_after.seconds,
        source:
      )

      cache_store.write(CACHE_KEY, serialize(status), expires_in: retry_after.seconds + CACHE_GRACE_PERIOD)
      status
    rescue StandardError => e
      Rails.logger.warn("Could not record Spotify rate limit status: #{e.class}: #{e.message}")
      status
    end

    def record_from_error!(error, source: nil, observed_at: Time.current)
      record!(retry_after: retry_after_seconds(error), source:, observed_at:)
    end

    def current(now: Time.current)
      status = deserialize(cache_store.read(CACHE_KEY))
      return if status.blank?
      return status if status.remaining_seconds(now:).positive?

      # 期限切れのキーは TTL に任せ、読み取り直後に別の worker が延長した制限を消さない。
      nil
    rescue StandardError => e
      Rails.logger.warn("Could not read Spotify rate limit status: #{e.class}: #{e.message}")
      nil
    end

    def retry_after_seconds(error)
      from_api_error = api_error_retry_after(error)
      return from_api_error if from_api_error

      response = error.response
      headers = response.respond_to?(:headers) ? response.headers : response&.[](:headers)
      retry_after = headers&.dig(:retry_after) || headers&.dig('retry-after')
      seconds = Integer(retry_after, exception: false)
      seconds if seconds&.positive?
    end

    def format_duration(total_seconds)
      total_seconds = total_seconds.to_i
      return I18n.t('admin.spotify_rate_limit.duration.seconds', seconds: 0) if total_seconds <= 0

      hours = total_seconds / 3600
      minutes = (total_seconds % 3600) / 60
      seconds = total_seconds % 60

      parts = []
      parts << I18n.t('admin.spotify_rate_limit.duration.hours', hours:) if hours.positive?
      parts << I18n.t('admin.spotify_rate_limit.duration.minutes', minutes:) if minutes.positive?
      parts << I18n.t('admin.spotify_rate_limit.duration.seconds', seconds:) if seconds.positive? || parts.empty?
      parts.join
    end

    private

    # SpotifyApi::ApiError#retry_after を最優先で読む。
    # 値が無い・数値にできない・0以下の場合は nil を返し、ヘッダーからの抽出にフォールバックさせる。
    def api_error_retry_after(error)
      return unless error.respond_to?(:retry_after)

      seconds = Integer(error.retry_after, exception: false)
      seconds if seconds&.positive?
    end

    def cache_store
      @cache_store || (Rails.env.test? ? Rails.cache : SharedStore.new)
    end

    def serialize(status)
      {
        retry_after: status.retry_after,
        observed_at: status.observed_at.iso8601(6),
        expires_at: status.expires_at.iso8601(6),
        source: status.source
      }
    end

    def deserialize(payload)
      return if payload.blank?

      payload = payload.symbolize_keys
      Status.new(
        retry_after: payload.fetch(:retry_after).to_i,
        observed_at: Time.zone.parse(payload.fetch(:observed_at)),
        expires_at: Time.zone.parse(payload.fetch(:expires_at)),
        source: payload[:source]
      )
    rescue KeyError, TypeError, ArgumentError
      nil
    end
  end
end
