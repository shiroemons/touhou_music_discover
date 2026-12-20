# frozen_string_literal: true

class SpotifyArtist < ApplicationRecord
  include StreamingPayload

  validates :spotify_id, presence: true, uniqueness: true
  validates :name, presence: true

  EXCLUDE_SPOTIFY_IDS = [
    '2XEx6N3gknSmtshM0PVuxu' # GUMI
  ].freeze
end
