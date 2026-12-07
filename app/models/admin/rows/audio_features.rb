# frozen_string_literal: true

module Admin
  class Rows
    class AudioFeatures < Rows
      def name(feature) = names.dig(feature.spotify_track_id, :track) || feature.spotify_id

      def sub(feature) = names.dig(feature.spotify_track_id, :album)

      private

      def names
        @names ||= SpotifyTrack.unscoped.where(id: records.map(&:spotify_track_id)).joins(:spotify_album)
                               .pluck(:id, :name, 'spotify_albums.name')
                               .to_h { |id, track, album| [id, { track:, album: }] }
      end
    end
  end
end
