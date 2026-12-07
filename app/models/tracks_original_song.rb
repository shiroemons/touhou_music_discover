# frozen_string_literal: true

class TracksOriginalSong < ApplicationRecord
  belongs_to :original_song, foreign_key: :original_song_code, inverse_of: :tracks_original_songs
  belongs_to :track

  # 外した紐づけは行ごと消える。公開データに反映していない変更として見つけられるよう、曲の更新日時に残す。
  after_destroy { track.update!(updated_at: Time.current) unless track.destroyed? }
end
