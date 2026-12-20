# frozen_string_literal: true

module SpotifyClient
  class Album
    # SpotifyApi (lib/spotify_api) 経由でアルバムを取得する新経路。
    class NativeBackend
      TIMEOUT_ERRORS = [Faraday::TimeoutError, Faraday::ConnectionFailed, Net::OpenTimeout].freeze

      def self.search_and_save_albums(keyword, year)
        offset = 0
        loop do
          page = SpotifyApi::Album.search(keyword, limit: SEARCH_LIMIT, offset:)
          page.items.each { |s_album| process_album(s_album) }
          offset += page.items.size
          # 検索は100件境界で next が nil でも、次の offset に結果が存在する。
          break if page.items.size < SEARCH_LIMIT

          yield offset if block_given?
          puts "year:#{year}\toffset: #{offset}"
          # リクエスト間に短いディレイを追加
          sleep 1
        rescue *TIMEOUT_ERRORS => e
          puts "Timeout error during search at offset #{offset} for year:#{year}. Retrying after 10 seconds..."
          puts "Error: #{e.message}"
          Admin::BulkRetrievalTracker.current&.retry_in(10, 'Spotify 検索のタイムアウト')
          sleep 10
          retry
        end
      end

      def self.process_album(s_album)
        spotify_album = resolve_spotify_album(s_album)
        return if spotify_album.nil? || spotify_album.edition_complete?

        simplified_tracks = fetch_all_tracks(spotify_album.spotify_id)
        Album.save_tracks(spotify_album, fetch_new_tracks(spotify_album, simplified_tracks))
      rescue *TIMEOUT_ERRORS => e
        puts "Timeout error processing album #{s_album.id}. Skipping..."
        puts "Error: #{e.message}"
      end

      def self.update_albums(spotify_albums)
        s_albums = SpotifyApi::Album.find_many(spotify_albums.map(&:spotify_id))
        albums_by_spotify_id = spotify_albums.index_by(&:spotify_id)
        s_albums.each do |s_album|
          spotify_album = albums_by_spotify_id[s_album.id]
          next unless spotify_album

          SpotifyAlbum.save_album(s_album) if s_album.external_ids&.dig('upc') == spotify_album.jan_code
        end
      rescue *SpotifyRetry::RATE_LIMIT_ERRORS => e
        SpotifyRateLimit.record_from_error!(e, source: 'SpotifyClient::Album.update_albums')
        raise
      end

      def self.fetch_and_process_album(spotify_id)
        found = SpotifyApi::Album.find(spotify_id)
        process_album(found) if found&.id == spotify_id
      rescue SpotifyApi::NotFoundError
        nil
      end

      def self.search_and_save_album_by_jan(album, logger:)
        s_album = matching_full_candidate(album.jan_code)
        return :missing if s_album.blank?

        if s_album.label != ::Album::TOUHOU_MUSIC_LABEL
          logger.info "Spotify album skipped because label is not #{::Album::TOUHOU_MUSIC_LABEL}: JAN #{album.jan_code}, Spotify ID #{s_album.id}, label #{s_album.label}"
          return :missing
        end

        existing_spotify_album = SpotifyAlbum.unscoped.find_by(spotify_id: s_album.id)
        if existing_spotify_album.present?
          return :skipped if existing_spotify_album.album_id == album.id

          logger.warn "Spotify album ID #{s_album.id} is already linked to another album: JAN #{album.jan_code}, existing album_id #{existing_spotify_album.album_id}"
          return :errors
        end

        process_album(s_album)
        spotify_album = SpotifyAlbum.unscoped.find_by(spotify_id: s_album.id)
        return :created if spotify_album&.album_id == album.id

        logger.warn "Spotify album was not saved for JAN #{album.jan_code}: Spotify ID #{s_album.id}"
        :errors
      end

      # 既存の SpotifyAlbum があれば API を叩かずに再利用する。
      # 新規のときだけフル取得する: GET /search が返す簡易オブジェクトは label と
      # external_ids を含まないため、そのまま SpotifyAlbum.save_album に渡すと
      # レーベル判定と UPC 照合が壊れる。
      def self.resolve_spotify_album(s_album)
        return if s_album&.id.blank?

        existing = SpotifyAlbum.find_by(spotify_id: s_album.id)
        return if existing && s_album.key?(:external_ids) && s_album.external_ids&.dig('upc') != existing.jan_code
        return existing if existing

        full_album = s_album.key?(:label) ? s_album : SpotifyApi::Album.find(s_album.id)
        SpotifyAlbum.save_album(full_album) if full_album&.id == s_album.id
      end
      private_class_method :resolve_spotify_album

      # GET /albums/{id} に埋め込まれた tracks は market を指定していなくても track
      # relinking の対象になり、id が市場別の relinked ID になる (linked_from.id が
      # 真の canonical ID を指す)。GET /albums/{id}/tracks (専用エンドポイント) は
      # relinking されず canonical ID を返す。既存の spotify_tracks.spotify_id は
      # canonical ID で保存されているため、埋め込みを再利用すると既存トラックとの照合に
      # 失敗し、同じ曲が重複保存される。だから 1 リクエスト節約のためだけに埋め込みを
      # 再利用してはならない。
      def self.fetch_all_tracks(spotify_id)
        items = []
        page = SpotifyApi::Album.tracks(spotify_id, limit: LIMIT, offset: 0)
        loop do
          items.concat(page.items)
          break if page.last_page? || page.items.empty?

          page = SpotifyApi::Album.tracks(spotify_id, limit: LIMIT, offset: items.size)
        end
        items
      end
      private_class_method :fetch_all_tracks

      # 簡易オブジェクトには ISRC がないので、不足・不完全な曲だけフル取得する。
      def self.fetch_new_tracks(spotify_album, simplified_tracks)
        existing = spotify_album.spotify_tracks.includes(:track).index_by(&:spotify_id)

        simplified_tracks.filter_map do |simplified_track|
          next if simplified_track.id.blank? || simplified_track.linked_from.present?

          row = existing[simplified_track.id]
          if row
            next unless row.matching_album?(spotify_album)
            next if row.payload&.dig('id') == row.spotify_id && row.payload.dig('external_ids', 'isrc') == row.isrc &&
                    row.name.present? && row.payload['linked_from'].blank? &&
                    row.payload.dig('album', 'id') == spotify_album.spotify_id && row.url.present? && row.duration_ms.to_i.positive? &&
                    row.disc_number == simplified_track.disc_number && row.track_number == simplified_track.track_number
          end

          full = SpotifyApi::Track.find(simplified_track.id)
          full if full&.id == simplified_track.id && full.disc_number == simplified_track.disc_number && full.track_number == simplified_track.track_number
        end
      end
      private_class_method :fetch_new_tracks

      # upc: 検索の結果も簡易オブジェクトで external_ids を含まないため、候補を順に
      # フル取得して UPC が一致する最初の1件を返す。lazy により一致した時点で
      # 以降の候補は取得しない。
      def self.matching_full_candidate(jan_code)
        candidates = SpotifyApi::Album.search("upc:#{jan_code}", limit: JAN_SEARCH_LIMIT)
        candidates.lazy.filter_map { |candidate| full_album_if_upc_matches(candidate, jan_code) }.first
      end
      private_class_method :matching_full_candidate

      def self.full_album_if_upc_matches(candidate, jan_code)
        full = SpotifyApi::Album.find(candidate.id)
        full if full&.id == candidate.id && full.external_ids&.fetch('upc', nil) == jan_code
      end
      private_class_method :full_album_if_upc_matches
    end
  end
end
