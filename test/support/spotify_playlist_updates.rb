# frozen_string_literal: true

# ログイン中の人と、まとめて更新の記録を Redis に用意する。
# テストは開発環境と同じ Redis を使うため、使ったキーは teardown で必ず消す。
module SpotifyPlaylistUpdates
  extend ActiveSupport::Concern

  included do
    setup do
      @user = User.create!(provider: 'spotify', uid: 'playlist-user', name: 'playlist-user',
                           nickname: 'Playlist User', email: 'playlist-user@example.com', image_url: '')
      store_auth
    end

    teardown { RedisPool.with { |redis| redis.del(auth_key, update_key, lock_key) } }
  end

  def auth_key = SpotifyApi::UserSession.redis_key(@user.id)

  def update_key = "playlist_update:#{@user.id}"

  def lock_key = Spotify::PlaylistUpdateLock.key(@user.id)

  def redis_set(key, value) = RedisPool.with { |redis| redis.set(key, value, ex: 60) }

  # アクセストークンは 1 時間で切れるのが普通なので、切れた状態をふだんの状態として扱う。
  def store_auth(expires_at: 1.day.ago)
    redis_set(auth_key, { uid: 'playlist-user', credentials: { token: 'USER_TOKEN', refresh_token: 'REFRESH_TOKEN', expires_at: expires_at.to_i } }.to_json)
  end

  def store_update(locked: false, **attributes)
    redis_set(update_key, { update_type: 'windows', status: 'processing', current: 120, total: 426, started_at: '2026-12-07 14:30:00 UTC' }.merge(attributes).to_json)
    locked ? redis_set(lock_key, 'token') : RedisPool.with { |redis| redis.del(lock_key) }
  end

  def with_unreachable_playlist_redis
    original = RedisPool.method(:with)
    RedisPool.define_singleton_method(:with) { |&_block| raise Redis::CannotConnectError, 'unreachable' }
    yield
  ensure
    RedisPool.define_singleton_method(:with, original)
  end
end
