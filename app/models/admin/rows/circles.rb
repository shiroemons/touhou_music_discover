# frozen_string_literal: true

module Admin
  class Rows
    class Circles < Rows
      def albums_count(circle) = albums_counts.fetch(circle.id, 0)

      def latest_distributed_on(circle) = latest_dates[circle.id]

      private

      def page_links
        CirclesAlbum.where(circle_id: records.map(&:id))
      end

      def albums_counts
        @albums_counts ||= page_links.group(:circle_id).count
      end

      def latest_dates
        @latest_dates ||= page_links
                          .joins('INNER JOIN ytmusic_albums ON ytmusic_albums.album_id = circles_albums.album_id')
                          .merge(YtmusicAlbum.unscoped.selected)
                          .group(:circle_id).maximum('ytmusic_albums.distributed_on')
      end
    end
  end
end
