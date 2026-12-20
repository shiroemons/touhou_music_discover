# frozen_string_literal: true

module Admin
  # 複数アルバムの表示名・サークル・ジャケット・配信状況をまとめて読む。
  class AlbumCatalog
    def initialize(albums, image_size: :small)
      @albums = albums.compact.uniq(&:id)
      @image_size = image_size
      Album.preload_display_titles(@albums)
    end

    def circle_name(album) = circle_names[album.id]

    def image_url(album)
      image_urls[album.id]
    end

    def distributed_on(album)
      distribution_dates[album.id]
    end

    # 表示名の解決が4サービスのアルバムと曲をすでに読んでいるため、ここでは問い合わせない。
    def delivery(album)
      catalog_size = album.display_title_resolution.candidates.flat_map { |candidate| candidate.tracks_by_track_id.keys }.uniq.size

      StreamingService.all.to_h { |service| [service.key, album_state(candidates(album, service), catalog_size)] }
    end

    def track_delivery(album, track)
      StreamingService.all.to_h do |service|
        delivered = candidates(album, service).any? { |candidate| candidate.tracks_by_track_id.key?(track.id) }
        [service.key, delivered ? :delivered : :absent]
      end
    end

    private

    def candidates(album, service)
      album.display_title_resolution.candidates.select { |candidate| candidate.service == service.key }
    end

    # サービスが申告する曲数を満たしていても、ほかのサービスにある曲が欠けていれば足りないとみなす。
    def album_state(candidates, catalog_size)
      return :absent if candidates.empty?

      short = candidates.any? do |candidate|
        candidate.reasons.include?(:missing_tracks) || candidate.tracks_by_track_id.size < [candidate.album_record.total_tracks.to_i, catalog_size].max
      end
      short ? :short : :delivered
    end

    def album_ids = @albums.map(&:id)

    def circle_names
      @circle_names ||= CircleNames.for(album_ids)
    end

    def image_urls
      @image_urls ||= CoverImages.for_albums(album_ids, size: @image_size)
    end

    def distribution_dates
      @distribution_dates ||= YtmusicAlbum.unscoped.selected.where(album_id: album_ids).pluck(:album_id, :distributed_on).to_h
    end
  end
end
