# frozen_string_literal: true

module SpotifyClient
  class Album
    class Collection
      MAX_RESULTS = 1000
      Failure = Data.define(:year, :offset, :album_id, :reason) do
        def description
          ["#{year}年", "offset=#{offset}", ("ID=#{album_id}" if album_id), reason].compact.join(' ')
        end
      end

      Result = Data.define(:completed_years, :failures, :remaining_years, :processed_albums) do
        def success? = failures.empty? && remaining_years.empty?
        def interrupted? = remaining_years.any?
        def failed? = interrupted? || (!success? && processed_albums.zero?)

        def message
          status = interrupted? ? '中断' : '確認終了'
          lines = ["Spotify アルバム#{status}（確認済み#{processed_albums}件、失敗#{failures.size}件）"]
          lines.concat(failures.first(10).map(&:description))
          lines << "未完了の年: #{remaining_years.join('、')}" if interrupted?
          lines.join("\n")
        end
      end

      def initialize(progress_callback: nil, sleeper: SpotifyRetry::DEFAULT_SLEEPER)
        @progress = progress_callback
        @sleeper = sleeper
        @failures = []
        @processed = 0
        @seen = Set.new
      end

      def call
        # 最新年を確認し終わるまで、過去年の検索にクォータを使わない。
        years = Time.zone.today.year.downto(2000).to_a
        completed = []
        @progress&.call(current: 0, total: years.size, message: 'Spotify アルバムを取得しています', reset: true)
        years.each_with_index do |year, index|
          progress(year, index, years.size)
          before = @failures.size
          search_year("#{KEYWORD} year:#{year}", year) { |offset| progress(year, index, years.size, offset) }
          completed << year if @failures.size == before
          @progress&.call(current: index + 1, total: years.size, message: "Spotify アルバムの確認を終了しました（#{year}年）")
        rescue *SpotifyRetry::TRANSIENT_ERRORS, SpotifyApi::Error => e
          record_failure(year, @offset, @album_id, e.class.name)
          Admin::BulkRetrievalTracker.current&.skipped_year(year)
          return Result.new(completed, @failures, years.drop(index), @processed)
        end
        Result.new(completed, @failures, [], @processed)
      end

      def search_year(keyword, year, offset: 0)
        @offset = offset
        loop do
          @album_id = nil
          page = request { SpotifyApi::Album.search(keyword, limit: SEARCH_LIMIT, offset: @offset) }
          page.items.each { |item| collect_album(item, year) }
          @offset += page.items.size
          # 100件境界では next が空でも後続の結果がある。
          break if page.items.size < SEARCH_LIMIT

          if @offset >= MAX_RESULTS
            record_failure(year, @offset, nil, '検索上限に達しました') if page.next_url.present? || page.total.to_i > MAX_RESULTS
            break
          end

          yield @offset if block_given?
          @sleeper.call(1)
        end
      end

      private

      def collect_album(item, year)
        @album_id = item.id
        return record_failure(year, @offset, nil, 'アルバムIDがありません') if @album_id.blank?
        return if @seen.include?(@album_id)

        outcome = request { Album.process_album(item) }
        return record_failure(year, @offset, @album_id, '楽曲の取得が不完全です') if outcome == :incomplete

        @seen << @album_id
        @processed += 1 unless outcome == :unmatched
      rescue SpotifyApi::NotFoundError, ActiveRecord::RecordInvalid => e
        record_failure(year, @offset, @album_id, e.class.name)
      end

      def request(&)
        SpotifyRetry.with_retry(source: 'SpotifyClient::Album.fetch_touhou_albums', tries: 3,
                                max_retry_after: DEFAULT_RATE_LIMIT_MAX_WAIT, sleeper: @sleeper, &)
      end

      def record_failure(year, offset, album_id, reason)
        failure = Failure.new(year, offset, album_id, reason)
        Rails.logger.warn("Spotify アルバム取得失敗 #{failure.description}")
        @failures << failure
      end

      def progress(year, current, total, offset = nil)
        detail = offset ? "#{year}年の検索結果を#{offset}件処理済み" : "#{year}年"
        @progress&.call(current:, total:, message: "Spotify アルバムを確認中（#{detail}）")
      end
    end
  end
end
