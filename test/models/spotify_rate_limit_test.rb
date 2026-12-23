# frozen_string_literal: true

require 'test_helper'

class SpotifyRateLimitTest < ActiveSupport::TestCase
  test '別のプロセスが短い制限を記録しても共有中の長い制限を維持する' do
    key = "rate_limit:#{SecureRandom.uuid}"
    stub_const(SpotifyRateLimit, :CACHE_KEY, key) do
      with_spotify_rate_limit_cache(SpotifyRateLimit::SharedStore.new) do
        SpotifyRateLimit.record!(retry_after: 7200, source: 'jobs')
        SpotifyRateLimit.record!(retry_after: 5, source: 'cli')

        assert_equal 'jobs', SpotifyRateLimit.current.source
        assert_operator RedisPool.get.ttl("#{Rails.env}:#{key}"), :>=, 7200
      end
    end
  ensure
    RedisPool.get.del("#{Rails.env}:#{key}")
  end

  test '不正な待機秒数は採用しない' do
    %w[0 -1 30x].each do |value|
      assert_nil SpotifyRateLimit.retry_after_seconds(api_error_with_headers(retry_after: nil, header_retry_after: value))
    end
  end

  test 'records and returns current Spotify retry after status' do
    cache = ActiveSupport::Cache::MemoryStore.new
    observed_at = Time.zone.parse('2026-05-06 12:00:00')

    with_spotify_rate_limit_cache(cache) do
      status = SpotifyRateLimit.record!(retry_after: 3267, source: 'test', observed_at:)

      assert_equal 3267, status.retry_after
      assert_equal observed_at + 3267.seconds, status.expires_at
      assert_equal 'test', status.source
      assert_equal '54分27秒', status.retry_after_duration

      current = SpotifyRateLimit.current(now: observed_at + 10.seconds)

      assert_equal 3267, current.retry_after
      assert_equal 3257, current.remaining_seconds(now: observed_at + 10.seconds)

      assert_nil SpotifyRateLimit.current(now: observed_at + 3268.seconds)
    end
  end

  test 'prefers the SpotifyApi::ApiError retry_after over header values' do
    error = api_error_with_headers(retry_after: 42, header_retry_after: '3267')

    assert_equal 42, SpotifyRateLimit.retry_after_seconds(error)
  end

  test 'falls back to header values when the SpotifyApi::ApiError retry_after is missing' do
    error = api_error_with_headers(retry_after: nil, header_retry_after: '3267')

    assert_equal 3267, SpotifyRateLimit.retry_after_seconds(error)
  end

  test 'formats durations for display' do
    assert_equal '54分27秒', SpotifyRateLimit.format_duration(3267)
    assert_equal '1時間1分1秒', SpotifyRateLimit.format_duration(3661)
    assert_equal '45秒', SpotifyRateLimit.format_duration(45)
  end

  test 'returns display times in Japan time' do
    status = SpotifyRateLimit::Status.new(
      retry_after: 3267,
      observed_at: Time.utc(2026, 5, 6, 3, 0, 0),
      expires_at: Time.utc(2026, 5, 6, 3, 54, 27),
      source: 'test'
    )

    assert_equal 'Asia/Tokyo', status.observed_at_jst.time_zone.name
    assert_equal Time.find_zone!('Asia/Tokyo').parse('2026-05-06 12:00:00'), status.observed_at_jst
    assert_equal Time.find_zone!('Asia/Tokyo').parse('2026-05-06 12:54:27'), status.expires_at_jst
  end

  private

  # retry_after 属性と Faraday レスポンスヘッダーの両方を持つ例外。優先順位の検証に使う。
  def api_error_with_headers(retry_after:, header_retry_after:)
    response = Struct.new(:headers).new({ 'retry-after' => header_retry_after })
    SpotifyApi::RateLimitError.new('429 Too Many Requests', status: 429, retry_after:, response:)
  end

  def with_spotify_rate_limit_cache(cache)
    SpotifyRateLimit.cache_store = cache
    yield
  ensure
    SpotifyRateLimit.cache_store = nil
  end
end
