# frozen_string_literal: true

module Admin
  # 候補や却下済みの版の配信日は使わず、採用版の確定日で数える。
  # 表示を切り替えてもアルバムが消えないよう、日付のないものも末尾に残す。
  class AlbumReleases
    attr_reader :selected

    def initialize(albums, selected:)
      dates = YtmusicAlbum.unscoped.selected.distribution_confirmed.select(:album_id, :distributed_on)
      @albums = albums.joins("LEFT JOIN (#{dates.to_sql}) releases ON releases.album_id = albums.id")
      @selected = selected.to_s.strip.presence
    end

    def counts
      @counts ||= @albums.group('releases.distributed_on').order('releases.distributed_on DESC NULLS LAST').count(:all)
    end

    def scope
      albums = @albums.select('releases.distributed_on AS release_day').preload(:circles)
                      .order('releases.distributed_on DESC NULLS LAST', jan_code: :desc, id: :asc)
      return albums unless selected
      return albums.where(releases: { distributed_on: nil }) if selected == 'pending'

      date = counts.keys.compact.find { |day| day.iso8601 == selected }
      date ? albums.where(releases: { distributed_on: date }) : albums.none
    end
  end
end
