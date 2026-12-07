# frozen_string_literal: true

module Admin
  # アルバムのジャケット画像の URL をまとめて引く。
  # payload は1件で数百 KB になることがあるため、レコードごと読み込まず URL だけを SQL で取り出す。
  class CoverImages
    # 一覧の行では原寸（640px）は重いので、表示サイズに近い画像を選ぶ。
    PIXELS = { small: 80, medium: 300 }.freeze
    SPOTIFY_IMAGE_INDEXES = { small: -1, medium: 1 }.freeze

    def self.for_albums(album_ids, size: :small)
      StreamingService.all.each_with_object({}) do |service, urls|
        missing_ids = album_ids - urls.keys
        break urls if missing_ids.empty?

        urls.merge!(new(service, size).urls_by(:album_id, service.current_albums.where(album_id: missing_ids)))
      end
    end

    def self.for_service_albums(service, ids, size: :small)
      new(service, size).urls_by(:id, service.album_class.unscoped.where(id: ids))
    end

    def initialize(service, size)
      @service = service
      @size = size
    end

    def urls_by(key, scope)
      scope.pluck(key, Arel.sql(url_sql)).each_with_object({}) do |(id, url), urls|
        urls[id] ||= resized(url) if url.present?
      end
    end

    private

    def url_sql
      case @service.key
      when :spotify
        "COALESCE(payload->'images'->#{SPOTIFY_IMAGE_INDEXES.fetch(@size)}->>'url', payload->'images'->0->>'url')"
      when :apple_music then "payload->'attributes'->'artwork'->>'url'"
      when :ytmusic then "payload->'thumbnails'->-1->>'url'"
      when :line_music then "payload->>'image_url'"
      end
    end

    def resized(url)
      pixels = PIXELS.fetch(@size)

      case @service.key
      when :apple_music then url.sub('{w}x{h}', "#{pixels}x#{pixels}")
      when :ytmusic then url.sub(/=w.*\z/, "=w#{pixels}-h#{pixels}")
      else url
      end
    end
  end
end
