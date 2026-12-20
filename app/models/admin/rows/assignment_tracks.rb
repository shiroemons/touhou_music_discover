# frozen_string_literal: true

module Admin
  class Rows
    # 原曲付けの曲の行。渡すアルバムは、曲のアルバムをすべて含むこと。
    class AssignmentTracks < Rows
      attr_reader :catalog

      def initialize(records, albums:, image_size: :small)
        super(records)
        @albums = albums.index_by(&:jan_code)
        @catalog = AlbumCatalog.new(albums, image_size:)
        ActiveRecord::Associations::Preloader.new(records: @records, associations: { original_songs: :original }).call
      end

      def album(track) = @albums.fetch(track.jan_code)

      def album_name(track) = album(track).display_name

      def track_name(track) = album(track).display_title_resolution.display_track_name(track)

      def circle_name(track) = catalog.circle_name(album(track))

      def image_url(track) = catalog.image_url(album(track))

      def track_number(track)
        candidates = album(track).display_title_resolution.candidates.index_by(&:service)
        TrackAlbumOrder::TRACK_NUMBER_SERVICES.each do |service|
          next unless candidates[service]

          number = candidates[service].tracks_by_track_id[track.id]&.track_number
          return number if number
        end
        nil
      end

      def original_song_options(track)
        track.original_songs.sort_by { |song| [song.original_code, song.track_number, song.code] }
             .map { |song| OriginalSongOption.for(song) }
      end

      # 貼り付けを始める行。ここから下へ配布する。
      def first_missing_track
        @first_missing_track ||= records.find { |track| track.original_songs.empty? }
      end
    end
  end
end
