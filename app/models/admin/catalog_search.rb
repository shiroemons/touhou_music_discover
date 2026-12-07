# frozen_string_literal: true

module Admin
  # アルバムと楽曲を、画面に出ている名前（4サービスの名前とサークル名）とコードで探す。
  # 1枚に複数のサークルや配信データがあっても行が増えないよう、JOIN せず ID の集合で絞る。
  module CatalogSearch
    class << self
      def albums(scope, pattern)
        scope.where(id: matching_albums(pattern).select(:id))
      end

      def tracks(scope, pattern)
        scope.where(id: matching_tracks(pattern).select(:id))
      end

      private

      def matching_albums(pattern)
        albums = Album.unscoped
        by_service_name = StreamingService.all.map do |service|
          albums.where(id: named(service.current_albums, pattern).select(:album_id))
        end
        circles_albums = CirclesAlbum.where(circle_id: named(Circle.unscoped, pattern).select(:id))

        [
          albums.where(Album.arel_table[:jan_code].matches(pattern)),
          albums.where(id: circles_albums.select(:album_id)),
          *by_service_name
        ].reduce(:or)
      end

      def matching_tracks(pattern)
        tracks = Track.unscoped
        by_service_name = StreamingService.all.map do |service|
          tracks.where(id: named(service.track_class.unscoped, pattern).select(:track_id))
        end

        [
          tracks.where(Track.arel_table[:isrc].matches(pattern)),
          tracks.where(Track.arel_table[:jan_code].matches(pattern)),
          tracks.where(jan_code: matching_albums(pattern).select(:jan_code)),
          *by_service_name
        ].reduce(:or)
      end

      def named(scope, pattern)
        scope.where(scope.klass.arel_table[:name].matches(pattern))
      end
    end
  end
end
