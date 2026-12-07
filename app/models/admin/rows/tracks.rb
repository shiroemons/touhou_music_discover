# frozen_string_literal: true

module Admin
  class Rows
    class Tracks < Rows
      def initialize(records)
        super
        ActiveRecord::Associations::Preloader.new(records: @records, associations: %i[album original_songs]).call
        share_albums
        @catalog = AlbumCatalog.new(@records.filter_map(&:album))
      end

      def sub(track) = track.display_album_name

      def image_url(track) = @catalog.image_url(track.album)

      def circle_name(track) = @catalog.circle_name(track.album)

      def distributed_on(track) = @catalog.distributed_on(track.album)

      def delivery(track) = @catalog.track_delivery(track.album, track)

      def original_song_titles(track)
        track.original_songs.sort_by { |song| [song.original_code, song.track_number, song.code] }.map(&:title)
      end

      private

      # 同じアルバムの曲が別々の Album を持つと、表示名の解決結果が共有されず曲ごとに引き直される。
      def share_albums
        albums = records.filter_map(&:album).index_by(&:id)
        records.each { |track| track.association(:album).target = albums[track.album.id] if track.album }
      end
    end
  end
end
