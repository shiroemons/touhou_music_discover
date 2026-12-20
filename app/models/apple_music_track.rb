# frozen_string_literal: true

class AppleMusicTrack < ApplicationRecord
  include AffectsAlbumTitle
  include StreamingPayload

  include StreamingTrackParent

  check_parent :apple_music_album
  validates :apple_music_id, presence: true, uniqueness: { scope: :apple_music_album_id }
  validates :name, :label, presence: true

  default_scope { includes(:album).order('albums.jan_code desc').order(disc_number: :asc).order(track_number: :asc) }

  belongs_to :album
  belongs_to :apple_music_album
  belongs_to :track

  delegate :jan_code, :is_touhou, :circle_name, to: :album, allow_nil: true
  delegate :isrc, to: :track, allow_nil: true
  delegate :image_url, to: :apple_music_album, allow_nil: true

  scope :apple_music_id, ->(apple_music_id) { find_by(apple_music_id:) }
  scope :is_touhou, -> { eager_load(:track).where(tracks: { is_touhou: true }) }
  scope :non_touhou, -> { eager_load(:track).where(tracks: { is_touhou: false }) }

  def self.fetch_tracks_and_albums(progress_callback: nil)
    tracks = Track.missing_apple_music_tracks
    total = tracks.count if progress_callback
    tracks.find_each.with_index do |track, index|
      progress_callback&.call(current: index, total:, message: "Apple Music アルバムとトラックを取得中（#{track.isrc}）")
      AppleMusicClient::Track.fetch_tracks_by_isrc(track.isrc)
    end
  end

  def self.save_track(apple_music_album, am_track)
    return unless apple_music_album && am_track

    payload = am_track.as_json
    return if am_track.artist_name.blank? || payload['id'] != am_track.id || !matching_parent?(payload, apple_music_album)

    StreamingTrackImport.save(
      apple_music_album, apple_music_album.apple_music_tracks, { apple_music_id: am_track.id }, am_track.isrc,
      name: am_track.name,
      artist_name: am_track.artist_name,
      composer_name: am_track.composer_name.to_s,
      url: am_track.url,
      release_date: am_track.release_date,
      disc_number: am_track.disc_number,
      track_number: am_track.track_number,
      duration_ms: am_track.duration_in_millis,
      payload:
    )
  end

  def self.matching_parent?(payload, edition)
    parents = payload&.dig('relationships', 'albums', 'data')
    parents.nil? || parents.any? { it['id'] == edition.apple_music_id }
  end
end
