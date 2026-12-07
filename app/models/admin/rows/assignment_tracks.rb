# frozen_string_literal: true

module Admin
  class Rows
    # 原曲付けの曲の行。渡すアルバムは、曲のアルバムをすべて含むこと。
    class AssignmentTracks < Rows
      # Track 自身は曲番を持たないため、TrackAlbumOrder と同じ優先順で配信データの曲番を使う。
      TRACK_NUMBER_SERVICES = %i[spotify apple_music line_music ytmusic].freeze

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

      def track_number(track) = track_numbers[track.id]

      def original_song_options(track)
        track.original_songs.sort_by { |song| [song.original_code, song.track_number, song.code] }
             .map { |song| OriginalSongOption.for(song) }
      end

      # 貼り付けを始める行。ここから下へ配布する。
      def first_missing_track
        @first_missing_track ||= records.find { |track| track.original_songs.empty? }
      end

      private

      def track_numbers
        @track_numbers ||= begin
          numbers = records.to_h { |track| [track.id, resolved_track_number(track)] }
          numbers.merge(replaced_spotify_track_numbers(numbers.select { |_id, number| number.nil? }.keys))
        end
      end

      def resolved_track_number(track)
        candidates = album(track).display_title_resolution.candidates.group_by(&:service)

        TRACK_NUMBER_SERVICES.each do |service|
          numbers = candidates.fetch(service, []).filter_map { |candidate| candidate.tracks_by_track_id[track.id]&.track_number }
          return numbers.min if numbers.any?
        end
        nil
      end

      # 表示名の解決は、差し替え前の Spotify アルバムを読まない。そこにしかない曲だけ別に引く。
      def replaced_spotify_track_numbers(track_ids)
        return {} if track_ids.empty?

        SpotifyTrack.unscoped.where(track_id: track_ids).group(:track_id).minimum(:track_number)
      end
    end
  end
end
