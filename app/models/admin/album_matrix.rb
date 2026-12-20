# frozen_string_literal: true

module Admin
  # アルバム詳細の「配信4行」と「曲×サービスの表」の元データ。
  # 表示名の解決がすでに4サービスのアルバムと曲を読んでいるため、ここでは追加の問い合わせをしない。
  class AlbumMatrix
    # record は配信側の曲（なければ nil）。state は :delivered / :absent
    Cell = Data.define(:service, :state, :record)
    Row = Data.define(:number, :track, :name, :cells, :original_songs)
    # fetched / total は取得済みの曲数とあるはずの曲数。state は :delivered / :short / :absent
    ServiceRow = Data.define(:service, :state, :album_record, :fetched, :total, :date, :url)

    def initialize(album:, tracks:)
      @album = album
      @tracks = tracks.to_a
    end

    def rows
      @rows ||= @tracks.each_with_index.map do |track, index|
        Row.new(
          number: index + 1,
          track:,
          name: resolution.display_track_name(track),
          cells: services.map { |service| cell(service, track) },
          original_songs: track.original_songs.sort_by(&:code)
        )
      end
    end

    def service_rows
      @service_rows ||= services.map { |service| service_row(service) }
    end

    def missing_original_songs_count
      @tracks.count { |track| track.original_songs.empty? }
    end

    private

    def services = StreamingService.all

    def resolution = @album.display_title_resolution

    def candidate(service)
      resolution.candidates.find { |candidate| candidate.service == service.key }
    end

    def cell(service, track)
      record = candidate(service)&.tracks_by_track_id&.fetch(track.id, nil)
      Cell.new(service:, state: record ? :delivered : :absent, record:)
    end

    def service_row(service)
      candidate = candidate(service)
      return ServiceRow.new(service:, state: :absent, album_record: nil, fetched: 0, total: 0, date: nil, url: nil) if candidate.nil?

      record = candidate.album_record
      fetched = candidate.tracks_by_track_id.size
      # サービスが申告する曲数を満たしていても、ほかのサービスにある曲が欠けていれば足りないとみなす。
      total = [record.total_tracks.to_i, @tracks.size].max
      ServiceRow.new(
        service:, state: fetched < total ? :short : :delivered, album_record: record, fetched:, total:,
        date: record.try(:distributed_on) || record.try(:release_date), url: external_url(record)
      )
    end

    def external_url(record)
      url = record.try(:url).to_s
      url if url.start_with?('http')
    end
  end
end
