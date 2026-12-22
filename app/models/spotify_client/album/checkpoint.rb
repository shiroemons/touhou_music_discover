# frozen_string_literal: true

module SpotifyClient
  class Album
    # 単独取得・一括取得・CLI は同じカタログを走査する。期限切れ後に古い
    # worker が戻ってきても、新しい worker の再開位置やロックには触れさせない。
    class Checkpoint
      class Busy < StandardError; end

      KEY = "spotify:#{Rails.env}:album_collection".freeze
      LEASE = 1.hour.to_i
      RETENTION = 7.days.to_i
      UPDATE = <<~LUA
        if redis.call('get', KEYS[1]) ~= ARGV[1] then return 0 end
        redis.call('expire', KEYS[1], ARGV[2])
        if ARGV[3] == '' then
          redis.call('del', KEYS[2])
        else
          redis.call('set', KEYS[2], ARGV[3], 'EX', ARGV[4])
        end
        return 1
      LUA
      RELEASE = <<~LUA
        if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) end
        return 0
      LUA

      def initialize
        @lock = "#{KEY}:lock"
        @token = SecureRandom.uuid
        @start_year = Time.zone.today.year
      end

      def with_lock
        acquired = RedisPool.get.set(@lock, @token, nx: true, ex: LEASE)
        raise Busy, 'Spotify アルバムを別の処理で取得中です。' unless acquired

        yield
      ensure
        RedisPool.get.eval(RELEASE, keys: [@lock], argv: [@token]) if acquired
      end

      def position
        saved = RedisPool.get.get(KEY)
        return unless saved

        start_year, year, offset = JSON.parse(saved)
        [year, offset] if start_year == @start_year
      end

      def save(year, offset)
        update([@start_year, year, offset].to_json)
      end

      def clear
        update('')
      end

      private

      def update(value)
        updated = RedisPool.get.eval(UPDATE, keys: [@lock, KEY], argv: [@token, LEASE, value, RETENTION])
        raise Busy, 'Spotify アルバム取得のロックが失効しました。' if updated.zero?
      end
    end
  end
end
