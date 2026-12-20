# frozen_string_literal: true

class YtmusicAlbum
  # YouTube Music は JAN・ISRC を返さないので、採用済みの他サービスの曲順と照合する。
  # 別言語の表記は同じ JAN の別サービスとサークルの別名も使う。
  class Match
    def initialize(album, payload)
      @album = album
      @payload = payload
      @sources = [album.apple_music_album, album.spotify_album].compact
    end

    def verifiable?
      @sources.any?
    end

    def tracks
      return {} unless @payload && verifiable?

      videos = Array(@payload['tracks'])
      return {} if videos.empty? || videos.pluck('video_id').compact_blank.uniq.size != videos.size
      return {} unless videos.pluck('track_number') == (1..videos.size).to_a

      sources = @sources.to_h do |source|
        rows = YtmusicAlbum.source_tracks(source).select do |row|
          row.album_id == @album.id && (!row.is_a?(SpotifyTrack) || row.matching_album?(source))
        end
        [source, rows]
      end
      orders = sources.transform_values { |rows| self.class.ordered_tracks(rows, videos.size) }
      # 複数枚組は同名曲だけでは盤を区別できない。採用中の他社同士でも通し順を確認する。
      multidisc = sources.values.any? { |rows| rows.any? { it.disc_number.to_i > 1 } }
      return {} if multidisc && orders.values.map { it.map(&:track_id) }.uniq.size != 1

      matches = orders.filter_map { |source, rows| match_tracks(source, rows, videos) unless rows.empty? }.uniq
      matches.one? ? matches.first : {}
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

    def match_tracks(source, rows, videos)
      return if source.total_tracks != videos.size
      return if source.release_date && @payload['year'].present? && source.release_date.year.to_s != @payload['year'].to_s
      return unless same_title?(source.name, @payload['title'])

      artists = source.is_a?(SpotifyAlbum) ? Array(source.payload&.dig('artists')).pluck('name') : [source.artist_name]
      return unless matching_artists?(artists, @payload['artists'])

      rows.zip(videos).to_h do |row, video|
        return unless same_title?(row.name, video['title'])
        return unless row.track.jan_code == @album.jan_code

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
      actual = Array(candidates).pluck('name').compact_blank.map { YtmusicAlbum.normalize_ytmusic_text(it).delete_suffix(' - topic') }
      source.intersect?(actual)
    end
  end
end
