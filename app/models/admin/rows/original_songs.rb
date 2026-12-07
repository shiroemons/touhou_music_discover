# frozen_string_literal: true

module Admin
  class Rows
    class OriginalSongs < Rows
      def sub(song)
        [
          original_titles[song.original_code],
          I18n.t('admin.relations.meta.track', track: song.track_number),
          (I18n.t('admin.values.original_song.duplicate') if song.is_duplicate)
        ].compact_blank.join(' / ')
      end

      def arrangements_count(song) = arrangements_counts.fetch(song.code, 0)

      private

      def original_titles
        @original_titles ||= Original.unscoped.where(code: records.map(&:original_code)).pluck(:code, :short_title).to_h
      end

      def arrangements_counts
        @arrangements_counts ||= TracksOriginalSong.where(original_song_code: records.map(&:code)).group(:original_song_code).count
      end
    end
  end
end
