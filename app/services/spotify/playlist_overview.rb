# frozen_string_literal: true

module Spotify
  # プレイリスト更新の画面に出す、原曲別プレイリストの状態。DB と Redis を読むだけで、Spotify には問い合わせない。
  class PlaylistOverview
    LastUpdate = Data.define(:type, :state, :current, :total, :failed_count, :started_at, :completed_at) do
      def running? = state == :running

      # 最後まで終わっていないので、同じ種別を最初からやり直す。
      def stopped? = %i[failed interrupted].include?(state)
    end

    # 記録は最後の 1 回しか残らないため、last_update が付くのは 5 種別のうち多くても 1 つ。
    Target = Data.define(:type, :songs_count, :last_update) do
      def retry? = last_update.present? && last_update.stopped?
    end

    Playlist = Data.define(:type, :original_title, :name, :url, :total)

    def initialize(user_id)
      @user_id = user_id
    end

    # :signed_out / :connected / :expired / :unavailable（Redis に届かない）
    def connection
      @connection ||= @user_id.blank? ? :signed_out : read_connection
    end

    def connected? = connection == :connected

    def user
      return @user if defined?(@user)

      @user = User.find_by(id: @user_id)
    end

    def targets
      @targets ||= PlaylistUpdateService::UPDATE_TYPES.map do |type|
        Target.new(type:, songs_count: songs_counts.fetch(type, 0), last_update: (last_update if last_update&.type == type))
      end
    end

    def last_update
      return @last_update if defined?(@last_update)

      @last_update = (read_last_update if connected?)
    end

    # 一覧を最後に取得したときの数。Spotify にある数とは限らない。
    def playlists_count
      @playlists_count ||= connected? ? SpotifyPlaylist.for_user(@spotify_user_id).count : 0
    end

    # 取得済みのプレイリストを、更新する種別の順に、原作ごとにまとめたもの。曲数は、最後に更新か取得をしたときの数。
    def playlists_by_type
      return {} unless connected?

      @playlists_by_type ||= read_playlists.group_by(&:type).slice(*PlaylistUpdateService::UPDATE_TYPES)
                                           .transform_values { it.group_by(&:original_title) }
    end

    # バナー・行のボタン・確認の 3 か所で食い違わないよう、1 回だけ読む。
    def rate_limit
      return @rate_limit if defined?(@rate_limit)

      @rate_limit = (SpotifyRateLimit.current if connected?)
    end

    private

    def read_playlists
      SpotifyPlaylist.for_user(@spotify_user_id).joins(original_song: :original)
                     .order('originals.series_order', 'original_songs.track_number', :name)
                     .pluck('originals.original_type', 'originals.short_title', :name, :spotify_url, :total)
                     .map { |type, original_title, name, url, total| Playlist.new(type:, original_title:, name:, url:, total:) }
    end

    # アクセストークンの期限は見ない。1 時間で切れるのが普通で、使うときに更新される。
    def read_connection
      @spotify_user_id = SpotifyApi::UserSession.find(@user_id)&.spotify_user_id
      @spotify_user_id ? :connected : :expired
    rescue JSON::ParserError
      # 例外の文には元の JSON（トークン）が入るため、ログに出さない。ログインし直すと上書きされる。
      Rails.logger.error('[Spotify::PlaylistOverview] Redis の認証情報を読めません')
      :expired
    rescue *Admin::ActionRunMonitor::REDIS_ERRORS => e
      Rails.logger.error("[Spotify::PlaylistOverview] Redis に届きません: #{e.class} - #{e.message}")
      :unavailable
    end

    # 分けて読むと、間に更新が終わったときに「更新中なのにロックがない」を見てしまうため、1 回で読む。
    def read_last_update
      json, lock = RedisPool.with { |redis| redis.mget("playlist_update:#{@user_id}", PlaylistUpdateLock.key(@user_id)) }
      info = JSON.parse(json.presence || '{}')
      return unless PlaylistUpdateService::UPDATE_TYPES.include?(info['update_type'])

      LastUpdate.new(
        type: info['update_type'], state: update_state(info, locked: lock.present?),
        current: info['current'].to_i, total: info['total'].to_i, failed_count: info['failed_count'].to_i,
        started_at: parse_time(info['started_at']), completed_at: parse_time(info['completed_at'])
      )
    rescue JSON::ParserError, *Admin::ActionRunMonitor::REDIS_ERRORS => e
      Rails.logger.error("[Spotify::PlaylistOverview] 最後の更新の記録を読めません: #{e.class} - #{e.message}")
      nil
    end

    # 更新中は必ずロックを持つ。制限の解除待ちで長く止まるのは正常なので、経過時間では判定しない。
    def update_state(info, locked:)
      case info['status']
      when 'completed' then info['failed_count'].to_i.positive? ? :partial : :completed
      when 'error' then :failed
      else locked ? :running : :interrupted
      end
    end

    def parse_time(value)
      Time.zone.parse(value) if value.present?
    end

    def songs_counts
      @songs_counts ||= OriginalSong.non_duplicated.joins(:original).group('originals.original_type').count
    end
  end
end
