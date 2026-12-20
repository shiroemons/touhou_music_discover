# frozen_string_literal: true

module Admin
  class Rows
    class StreamingAlbums < Rows
      def sub(service_album) = album_for(service_album)&.jan_code

      def image_url(service_album) = image_urls[service_album.id]

      def circle_name(service_album) = circle_names[service_album.album_id]

      def external_url(service_album) = service_album.url

      def tracks_ratio(service_album)
        [fetched_counts.fetch(service_album.id, 0), service_album.total_tracks.to_i]
      end

      private

      def service
        @service ||= StreamingService.for_model(records.first.class)
      end

      def album_for(service_album) = albums[service_album.album_id]

      def albums
        @albums ||= Album.unscoped.where(id: records.filter_map(&:album_id)).index_by(&:id)
      end

      def circle_names
        @circle_names ||= CircleNames.for(records.map(&:album_id))
      end

      def image_urls
        @image_urls ||= CoverImages.for_service_albums(service, records.map(&:id))
      end

      def fetched_counts
        @fetched_counts ||= service.current_tracks
                                   .where(service.album_foreign_key => records.map(&:id))
                                   .group(service.album_foreign_key).distinct.count(:track_id)
      end
    end
  end
end
