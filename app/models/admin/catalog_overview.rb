# frozen_string_literal: true

module Admin
  # カタログの規模、配信の揃い具合、取り込みの波。
  class CatalogOverview
    Totals = Data.define(:albums, :touhou_albums, :tracks, :circles, :original_songs)
    ServiceGap = Data.define(:service, :missing, :rate)
    # missing は、4サービスのどれかにないアルバム。サービス別の合計とは一致しない（2つ以上に欠けるアルバムがある）。
    Gaps = Data.define(:missing, :complete_count, :rate, :services)

    def totals
      @totals ||= Totals.new(
        albums: ListCount.for('albums'),
        touhou_albums: ListCount.for('albums', { touhou: 'true' }, key: :touhou_albums),
        tracks: ListCount.for('tracks'),
        circles: ListCount.for('circles'),
        original_songs: ListCount.for('original_songs')
      )
    end

    def gaps
      @gaps ||= begin
        missing = ListCount.for('albums', { not_delivered: 'any' })
        Gaps.new(missing:, complete_count: totals.albums.count - missing.count, rate: delivered_rate(missing), services: service_gaps)
      end
    end

    # 古い回から順に返す。
    def waves(limit: 10)
      import_waves.recent(limit).reverse
    end

    def releases = @releases ||= ReleaseForecast.new

    # 次の追加配信の見込み。実績が足りないときは nil。
    def release_forecast
      return @release_forecast if defined?(@release_forecast)

      @release_forecast = releases.forecast
    end

    def latest_wave = import_waves.latest

    # 最新の回のうち、4サービスのどれかにないアルバム。
    def latest_wave_missing
      @latest_wave_missing ||= ListCount.for('albums', { wave: latest_wave&.key, not_delivered: 'any' })
    end

    # 原曲が残っている回。新しい回から順に返す。
    def unfinished_waves
      import_waves.all.select { |wave| wave.missing_albums_count.positive? }
    end

    private

    def import_waves
      @import_waves ||= ImportWaves.new
    end

    # 欠けの多い順。欠けのないサービスは含めない。
    def service_gaps
      gaps = StreamingService.all.map do |service|
        missing = ListCount.for('albums', { not_delivered: service.key.to_s }, key: service.key)
        ServiceGap.new(service:, missing:, rate: delivered_rate(missing))
      end
      gaps.select { |gap| gap.missing.any? }.sort_by.with_index { |gap, index| [-gap.missing.count, index] }
    end

    # 欠けが残っているのに 100% と出ないよう、切り捨てる。
    def delivered_rate(missing)
      total = totals.albums.count
      return 0.0 if total.zero?

      ((total - missing.count) * 1000 / total) / 10.0
    end
  end
end
