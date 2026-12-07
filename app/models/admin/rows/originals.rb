# frozen_string_literal: true

module Admin
  class Rows
    class Originals < Rows
      def sub(original) = original.short_title

      # 検証を通らない一括投入で定義にない種別が入ると nil になる。直すための一覧まで開けなくしない。
      def original_type_label(original) = original.original_type&.then { Original::TYPE_LABELS.fetch(it.to_sym) }

      def original_songs_count(original) = original_songs_counts.fetch(original.code, 0)

      private

      def original_songs_counts
        @original_songs_counts ||= OriginalSong.unscoped.where(original_code: records.map(&:code)).group(:original_code).count
      end
    end
  end
end
