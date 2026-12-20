# frozen_string_literal: true

class YtmusicAlbum
  # YouTube Music は JAN・ISRC を返さないので、採用済みの他サービスの曲順と照合する。
  # 別言語の表記は同じ JAN の別サービスとサークルの別名も使う。
  class Match
    attr_reader :reason, :positions

    def initialize(album, payload)
      @album = album
      @payload = payload
      @sources = [album.apple_music_album, album.spotify_album].compact
      @positions = {}
    end

    def verifiable?
      @sources.any?
    end

    def self.valid_listing?(videos, total, playlist_url)
      return false unless videos.is_a?(Array) && videos.any? && videos.size == total && videos.all?(Hash)
      return false unless videos.pluck('video_id').uniq.size == total && videos.pluck('track_number') == (1..total).to_a

      playlist = videos.first['playlist_id']
      return false if playlist_url.present? && playlist_url != "https://music.youtube.com/playlist?list=#{playlist}"

      videos.all? do |video|
        id = video['video_id']
        [id, playlist, video['title']].all? { it.is_a?(String) && it.present? } &&
          video['playlist_id'] == playlist && video['url'] == "https://music.youtube.com/watch?v=#{id}&list=#{playlist}"
      end
    end

    def tracks
      @reason = nil
      return hold('照合できる採用版なし') unless verifiable?

      videos = @payload['tracks'] if @payload.is_a?(Hash)
      return hold('曲目が不完全') unless videos.is_a?(Array) && videos.any? && videos.all?(Hash)
      return hold('動画IDの欠落・重複') if videos.pluck('video_id').compact_blank.uniq.size != videos.size
      return hold('通し曲番の欠落・重複・順序違い') unless videos.pluck('track_number') == (1..videos.size).to_a

      sources = @sources.to_h do |source|
        rows = YtmusicAlbum.source_tracks(source).to_a
        return hold('採用版の親・楽曲が不一致') unless rows.all? { valid_parent?(it, source) }

        [source, rows]
      end
      orders = sources.transform_values { |rows| self.class.ordered_tracks(rows, videos.size) }
      complete = orders.values.find(&:any?)
      return hold('採用版の曲数・曲順を確定できない') unless complete

      @positions = complete.to_h { |row| [row.track_id, [row.disc_number || 1, row.track_number]] }
      sources.each do |source, rows|
        return hold('採用版の総曲数が不一致') unless source.total_tracks == videos.size
        return hold('採用版間で盤・曲順が矛盾') unless consistent_order?(rows, complete)
      end

      matches = orders.filter_map { |source, rows| match_tracks(source, rows, videos) unless rows.empty? }.uniq
      matches.one? ? matches.first : hold('発売年・作品名・アーティスト・曲名を確認できない')
    end

    # 各盤で1から振り直す配信と、全盤を通して採番する配信の両方を扱う。
    def self.ordered_tracks(rows, total)
      return [] unless rows.size == total && rows.map(&:track_id).uniq.size == total
      return [] if rows.any? { it.track_number.nil? }

      ordered = rows.sort_by { |row| [row.disc_number || 1, row.track_number] }
      discs = ordered.group_by { it.disc_number || 1 }
      return [] unless discs.keys == (1..discs.size).to_a
      return [] if discs.size > 1 && rows.any? { it.disc_number.nil? }

      sequential = ->(tracks) { tracks.map(&:track_number) == (1..tracks.size).to_a }
      return [] unless sequential.call(ordered) || discs.values.all?(&sequential)

      ordered
    end

    private

    def hold(reason)
      @reason = reason
      {}
    end

    def valid_parent?(row, source)
      row.album_id == @album.id && row.track&.jan_code == @album.jan_code &&
        (!row.is_a?(SpotifyTrack) || row.matching_album?(source))
    end

    # 欠落した曲を詰めて並べると途中の欠落を判定できない。完全な版から盤内と通しの
    # 両方の位置を求め、既知の全曲が一方の採番規則だけで説明できることを確認する。
    def consistent_order?(rows, complete)
      return false unless rows.map(&:track_id).uniq.size == rows.size

      disc_counts = Hash.new(0)
      positions = {}
      complete.each_with_index do |row, index|
        disc = row.disc_number || 1
        positions[row.track_id] = [disc, disc_counts[disc] += 1, index + 1]
      end
      [1, 2].any? do |number|
        rows.all? do |row|
          expected = positions[row.track_id]
          expected && (row.disc_number || (1 if disc_counts.one?)) == expected.first && row.track_number == expected[number]
        end
      end
    end

    def match_tracks(source, rows, videos)
      return if source.total_tracks != videos.size
      return if source.release_date && @payload['year'].present? && source.release_date.year.to_s != @payload['year'].to_s
      return unless same_title?(source.name, @payload['title'])

      artists = source.is_a?(SpotifyAlbum) ? Array(source.payload&.dig('artists')).pluck('name') : [source.artist_name]
      return unless matching_artists?(artists, @payload['artists'])

      rows.zip(videos).to_h do |row, video|
        return unless same_title?(row.name, video['title'])

        if video['artists'].present?
          credits = Array(row.payload&.dig('artists')).pluck('name')
          credits << row.artist_name if row.is_a?(AppleMusicTrack)
          return unless matching_artists?(artists + credits, video['artists'])
        end

        [row.track_id, video]
      end
    end

    def same_title?(left, right)
      # 数字・括弧内の版名やインスト表記を消すと、同じシリーズの別作品を区別できない。
      first, second = [left, right].map { YtmusicAlbum.normalized_ytmusic_title(it).gsub(/\s+/, '') }
      first.present? && first == second
    end

    def matching_artists?(artists, candidates)
      names = artists.compact_blank.flat_map { |artist| [artist, *Circle::SPOTIFY_ARTIST_TO_CIRCLE[artist]] }
      names << 'Inorai' if names.include?('イノライ')
      source = names.map { YtmusicAlbum.normalize_ytmusic_text(it) }
      actual = Array(candidates).grep(Hash).pluck('name').compact_blank.map { YtmusicAlbum.normalize_ytmusic_text(it).delete_suffix(' - topic') }
      source.intersect?(actual)
    end
  end
end
