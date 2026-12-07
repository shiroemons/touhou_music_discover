# frozen_string_literal: true

module Admin
  class Rows
    class Playlists < Rows
      def sub(playlist) = original_titles[playlist.original_song_code]

      def external_url(playlist) = playlist.spotify_url

      private

      def original_titles
        @original_titles ||= OriginalSong.unscoped.where(code: records.filter_map(&:original_song_code)).joins(:original)
                                         .pluck(:code, 'originals.short_title').to_h
      end
    end
  end
end
