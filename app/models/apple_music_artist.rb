# frozen_string_literal: true

class AppleMusicArtist < ApplicationRecord
  include StreamingPayload

  validates :apple_music_id, presence: true, uniqueness: true
  validates :name, presence: true

  def self.save_artist(am_artist)
    apple_music_artist = find_or_initialize_by(apple_music_id: am_artist.id)
    apple_music_artist.update!(
      name: am_artist.name,
      url: am_artist.url,
      payload: am_artist.as_json
    )
  end
end
