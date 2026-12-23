# frozen_string_literal: true

require 'test_helper'

module Spotify
  class CatalogQuotaTest < ActiveSupport::TestCase
    test '日本時間の日付ごとに上限を共有し、拒否した分は加算しない' do
      now = Time.utc(2026, 12, 20, 14, 59, 59)
      stub_const(CatalogQuota, :KEY_PREFIX, "test:#{SecureRandom.uuid}") do
        quota = CatalogQuota.new(now:, limit: 1)

        assert_nil quota.blocked_message
        assert_equal 1, quota.reserve!
        assert_match(/本日の上限/, quota.blocked_message)
        assert_raises(CatalogQuota::Blocked) { CatalogQuota.new(now:, limit: 1).reserve! }
        assert_equal 1, quota.used
        assert_operator RedisPool.get.ttl(quota.key), :>, 0
        assert_equal 0, CatalogQuota.new(now: now + 1.second, limit: 1).used
      ensure
        RedisPool.get.del(quota.key)
      end
    end

    test 'カタログ検索の通信を計測し、プレイリスト取得と制限中の送信は含めない' do
      stub_const(CatalogQuota, :KEY_PREFIX, "test:#{SecureRandom.uuid}") do
        quota = CatalogQuota.new
        SpotifyRateLimit.cache_store = ActiveSupport::Cache::MemoryStore.new
        client = SpotifyApi::Client.new(Struct.new(:adapter, :access_token).new(:net_http, 'stub'))
        search = stub_request(:get, 'https://api.spotify.com/v1/search?q=test').to_return_json(body: { albums: { items: [] } })
        stub_request(:get, 'https://api.spotify.com/v1/playlists/abc').to_return_json(body: { id: 'abc' })
        client.get('search', { q: 'test' })
        SpotifyRateLimit.record!(retry_after: 120)
        client.get('playlists/abc')
        assert_raises(CatalogQuota::Blocked) { client.get('search', { q: 'test' }) }
        assert_requested search, times: 1
        assert_equal 1, quota.used
      ensure
        SpotifyRateLimit.cache_store = nil
        RedisPool.get.del(quota.key)
      end
    end
  end
end
