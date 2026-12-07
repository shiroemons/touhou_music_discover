# frozen_string_literal: true

module Admin
  class Rows
    class StreamingTracks < Rows
      def sub(service_track) = album_names[service_track[service.album_foreign_key]]

      def circle_name(service_track) = circle_names[service_track.album_id]

      def isrc(service_track) = isrcs[service_track.track_id]

      def external_url(service_track) = service_track.url

      private

      def service
        @service ||= StreamingService.for_model(records.first.class)
      end

      def album_names
        @album_names ||= service.album_class.unscoped
                                .where(id: records.map { |record| record[service.album_foreign_key] })
                                .pluck(:id, :name).to_h
      end

      def circle_names
        @circle_names ||= CircleNames.for(records.map(&:album_id))
      end

      def isrcs
        @isrcs ||= Track.where(id: records.map(&:track_id)).pluck(:id, :isrc).to_h
      end
    end
  end
end
