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

      matches = @sources.filter_map { |source| match_tracks(source, videos) }.uniq
      matches.one? ? matches.first : {}
    end

    private

    def match_tracks(source, videos)
      return if source.total_tracks != videos.size
      return if source.release_date && @payload['year'].present? && source.release_date.year.to_s != @payload['year'].to_s
      return unless same_title?(source.name, @payload['title'])

      artists = source.is_a?(SpotifyAlbum) ? Array(source.payload&.dig('artists')).pluck('name') : [source.artist_name]
      return unless matching_artists?(artists, @payload['artists'])

      rows = YtmusicAlbum.source_tracks(source).select do |row|
        row.album_id == @album.id && (!row.is_a?(SpotifyTrack) || row.matching_album?(source))
      end
      return unless rows.size == videos.size && rows.map(&:track_id).uniq.size == rows.size
      return unless rows.map(&:track_number) == (1..rows.size).to_a && rows.filter_map(&:disc_number).uniq.size <= 1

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
