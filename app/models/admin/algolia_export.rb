# frozen_string_literal: true

require 'shellwords'

module Admin
  # 公開データ（Algolia 用の JSON）に、まだ出力していないアルバム。
  # 出力は手元のコマンドで行い、公開したかどうかをアプリからは確かめられないため、人が押した記録と比べる。
  class AlgoliaExport
    REDIS_KEY = 'admin:algolia_exported_at'
    # 記録がないときに遡る期間。記録が消えても、最近の分をもう一度案内するだけで済む。
    DEFAULT_PERIOD = 30.days
    # JAN を並べたコマンドが長くなりすぎるため、これを超えたら全件の出力に切り替える。
    JAN_CODES_LIMIT = 200

    class << self
      # テストは開発環境と同じ Redis を使うため、記録を別のキーに分けられるようにする
      attr_writer :redis_key

      def redis_key
        @redis_key || REDIS_KEY
      end
    end

    # 対象を調べ始めた時刻。出力を記録するときは、押した時刻ではなくこれを record! に渡す。
    # コマンドを写してから押すまでの間に原曲を付けたアルバムを、出力済みにしないため。
    attr_reader :checked_at

    def initialize
      @checked_at = Time.current
    end

    def pending_jans
      @pending_jans ||= albums_changed_since(recorded_at || DEFAULT_PERIOD.ago)
                        .where(is_touhou: true, jan_code: finished_jan_codes)
                        .order(jan_code: :desc)
                        .pluck(:jan_code)
    end

    def command
      target = if pending_jans.size > JAN_CODES_LIMIT
                 'FULL_EXPORT=1'
               else
                 "JAN_CODES=#{Shellwords.escape(pending_jans.join(','))}"
               end
      "#{target} devbox run export:for_algolia"
    end

    def recorded_at
      return @recorded_at if defined?(@recorded_at)

      @recorded_at = read_recorded_at
    end

    def record!(at:)
      raise ArgumentError, 'at must not be in the future' if at.future?

      # 前から開いたままの画面で押しても、新しい記録を古い時刻に戻さない
      RedisPool.get.set(self.class.redis_key, [at, read_recorded_at].compact.max.iso8601(6))
    end

    private

    # 公開データの中身が変わる出来事: 原曲を付けた・外した、東方フラグが変わった、配信が増えた・差し替わった。
    # 配信側の更新日時は、中身が同じでも一括の取り直しで全件が動くため使わない。
    def albums_changed_since(time)
      recent = { created_at: time.. }
      assigned_tracks = TracksOriginalSong.where(recent).select(:track_id)
      replaced_albums = LineMusicAlbumReplacementHistory.where(recent).select(:line_music_album_id)
      albums = Album.unscoped

      [
        # 原曲を外したことは、曲の更新日時にだけ残る
        { jan_code: Track.where(updated_at: time..).select(:jan_code) },
        { jan_code: Track.where(id: assigned_tracks).select(:jan_code) },
        { id: LineMusicAlbum.unscoped.where(id: replaced_albums).select(:album_id) },
        { id: StreamingAlbumChange.where(recent).select(:album_id) },
        *StreamingService.all.map { |service| { id: service.current_tracks.where(recent).select(:album_id) } }
      ].map { |condition| albums.where(condition) }.reduce(:or)
    end

    def finished_jan_codes
      Track
        .left_joins(:tracks_original_songs)
        .group(:jan_code)
        .having('BOOL_AND(tracks_original_songs.id IS NOT NULL)')
        .select(:jan_code)
    end

    def read_recorded_at
      value = RedisPool.get.get(self.class.redis_key)
      Time.zone.parse(value) if value
    rescue *ActionRunMonitor::REDIS_ERRORS => e
      # 実行中の表示と同じく、Redis に届かなくてもホームは表示できるようにする
      Rails.logger.error("[Admin::AlgoliaExport] Redis から出力の記録を取得できません: #{e.class} - #{e.message}")
      nil
    end
  end
end
