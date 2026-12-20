# frozen_string_literal: true

module YtMusic
  class Album < Base
    class << self
      def find(id)
        response = super(id, 'album')
        return nil if response['error'].present?

        if extract_header(response).nil?
          Rails.logger.warn "YtMusic::Album.find: browse_id=#{id} のアルバムのコンテンツが取得できませんでした (削除/視聴不可の可能性があります)"
          return nil
        end

        Album.new response
      end

      def search(query)
        super(query, 'albums')
      end

      def search_songs(query)
        Base.search(query, 'songs')
      end

      # レスポンスからアルバムのヘッダー情報（タイトル・サブタイトル等）を取り出す。
      # 削除/視聴不可のアルバムでは `contents` 自体が存在せず、この戻り値がnilになる。
      def extract_header(response)
        Response.value(response, Hash, 'contents', 'twoColumnBrowseResultsRenderer', 'tabs', 0, 'tabRenderer', 'content', 'sectionListRenderer', 'contents', 0, 'musicResponsiveHeaderRenderer')
      end
    end

    attr_reader :title, :type, :year, :artists,
                :track_total_count, :duration_text, :thumbnails, :playlist_url,
                :tracks, :duration_seconds

    def initialize(response)
      header = self.class.extract_header(response)
      raise ArgumentError, 'アルバムのコンテンツが取得できませんでした（削除/視聴不可の可能性があります）' if header.nil?

      @title = Response.value(header, String, 'title', 'runs', 0, 'text')
      subtitle = Response.items(header, 'subtitle', 'runs')
      @type = subtitle&.shift&.dig('text')
      @year = extract_year_from_subtitle(subtitle)
      strapline_text_one = Response.items(header, 'straplineTextOne', 'runs')
      artist_contents = strapline_text_one.reject { [' • ', '、'].include?(it['text']) }
      # straplineTextOneが欠落した縮退レスポンスでも空配列を設定し、以降の項目を組み立てる
      # （縮退の検出はdegraded?に任せる）。
      @artists = artist_contents.present? ? artist_contents.map { Artist.new it } : []

      @track_total_count = Response.value(header, String, 'secondSubtitle', 'runs', 0, 'text').to_i
      @duration_text = Response.value(header, String, 'secondSubtitle', 'runs', 2, 'text')
      thumbnails = Response.items(header, 'thumbnail', 'musicThumbnailRenderer', 'thumbnail', 'thumbnails')
      @thumbnails = thumbnails.map { Thumbnail.new it }
      @playlist_url = Response.value(response, String, 'microformat', 'microformatDataRenderer', 'urlCanonical')
      track_contents = Response.items(response, 'contents', 'twoColumnBrowseResultsRenderer', 'secondaryContents', 'sectionListRenderer', 'contents', 0, 'musicShelfRenderer', 'contents')
      @tracks = track_contents.map { Track.new it, album_artists: @artists }
      @duration_seconds = @tracks.sum { it.duration_seconds.to_i }
      super()
    end

    # playlist_id が欠けても動画単体は再生できる。再生先の保存時には別途全項目を検証する。
    def degraded?
      tracks.blank? || tracks.none?(&:playable?) || title.blank? || artists.none? { it.name.present? } ||
        thumbnails.none? { it.url.is_a?(String) && it.url.present? } || playlist_url.blank? ||
        tracks.size != track_total_count || tracks.any? { it.title.blank? || !it.playable? }
    end

    # 再生可能（video_idとtrack_numberが揃っている）なトラックの件数。
    def playable_track_count
      Array(tracks).count(&:playable?)
    end

    private

    def extract_year_from_subtitle(subtitle)
      return nil unless subtitle

      last_element = subtitle.pop
      return nil unless last_element

      text = last_element['text']
      return nil unless text.is_a?(String)

      text.to_i.to_s
    end
  end
end
