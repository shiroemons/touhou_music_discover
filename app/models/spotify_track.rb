# frozen_string_literal: true

class SpotifyTrack < ApplicationRecord
  include AffectsAlbumTitle
  include StreamingPayload

  include StreamingTrackParent

  check_parent :spotify_album
  validates :spotify_id, presence: true, uniqueness: { scope: :spotify_album_id }
  validates :name, :label, presence: true

  default_scope { includes(:album).order('albums.jan_code desc').order(disc_number: :asc).order(track_number: :asc) }

  has_one :spotify_track_audio_feature, dependent: :destroy

  belongs_to :album
  belongs_to :spotify_album
  belongs_to :track

  delegate :jan_code, :is_touhou, :circle_name, to: :album, allow_nil: true
  delegate :isrc, to: :track, allow_nil: true
  delegate :image_url, to: :spotify_album, allow_nil: true

  scope :is_touhou, -> { eager_load(:track).where(tracks: { is_touhou: true }) }
  scope :non_touhou, -> { eager_load(:track).where(tracks: { is_touhou: false }) }
  scope :spotify_id, ->(spotify_id) { find_by(spotify_id:) }
  # 外部親IDを保存していなかった旧データは残し、別版と判明した曲だけを除外する。
  scope :matching_album, lambda {
    where(<<~SQL.squish)
      spotify_tracks.payload->'album'->>'id' IS NULL OR EXISTS (
        SELECT 1 FROM spotify_albums parent
        WHERE parent.id = spotify_tracks.spotify_album_id
          AND parent.spotify_id = spotify_tracks.payload->'album'->>'id'
      )
    SQL
  }
  scope :album_spotify_id, ->(spotify_id) { eager_load(:spotify_album).where(spotify_album: { spotify_id: }) }
  scope :bpm, ->(bpm) { eager_load(:spotify_track_audio_feature).where(spotify_track_audio_feature: { tempo: bpm }) }

  def self.save_track(spotify_album, s_track)
    return nil if spotify_album.blank? || s_track.blank?

    payload = s_track.as_json
    return if payload['linked_from'].present? || payload.dig('album', 'id') != spotify_album.spotify_id
    return if payload['id'] != s_track.id

    StreamingTrackImport.save(
      spotify_album, spotify_album.spotify_tracks, { spotify_id: s_track.id }, s_track.external_ids&.dig('isrc'),
      name: s_track.name,
      url: s_track.external_urls&.dig('spotify'),
      release_date: spotify_album.release_date,
      disc_number: s_track.disc_number,
      track_number: s_track.track_number,
      duration_ms: s_track.duration_ms,
      payload:
    )
  end

  def matching_album?(parent)
    external_id = payload&.dig('album', 'id')
    spotify_album_id == parent.id && (external_id.nil? || external_id == parent.spotify_id)
  end

  def artist_name
    payload['artists']&.map { it['name'] }&.join(' / ')
  end
end
