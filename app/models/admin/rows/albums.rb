# frozen_string_literal: true

module Admin
  class Rows
    class Albums < Rows
      delegate :circle_name, :image_url, :distributed_on, :delivery, to: :@catalog

      # 表示名はレコード側のメソッドで読まれるため、読まれる前に一括解決を済ませておく。
      def initialize(records, image_size: :small)
        super(records)
        @catalog = AlbumCatalog.new(@records, image_size:)
      end

      # どのサービスにも名前がないアルバムは、JAN が名前の代わりに出ている。
      def sub(album)
        album.jan_code unless album.display_name == album.jan_code
      end

      def tracks_count(album)
        tracks_counts.fetch(album.jan_code, 0)
      end

      def missing_original_songs_count(album)
        missing_counts.fetch(album.jan_code, 0)
      end

      private

      def tracks_counts
        @tracks_counts ||= page_tracks.group(:jan_code).count
      end

      def missing_counts
        @missing_counts ||= page_tracks.missing_original_songs.group(:jan_code).count
      end

      def page_tracks
        Track.where(jan_code: records.map(&:jan_code))
      end
    end
  end
end
