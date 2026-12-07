# frozen_string_literal: true

module Admin
  # 原曲付けの候補と、選択済みの原曲に出す値。
  # 画面では曲名と作品名だけを見せる。同じ曲名が複数の作品にあるので、コードまで並べた label も渡す。
  module OriginalSongOption
    def self.for(original_song)
      {
        value: original_song.code,
        label: [original_song.code, original_song.title, original_song.original_title, original_song.composer].compact_blank.uniq.join(' / '),
        title: original_song.title,
        source: original_song.original_short_title
      }
    end
  end
end
