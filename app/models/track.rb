# frozen_string_literal: true

class Track < ApplicationRecord
  ORIGINAL_OR_OTHER_TITLES = %w[オリジナル その他].freeze

  has_many :tracks_original_songs, dependent: :destroy
  # 消すのは紐づけだけで、原曲は残る。既定の delete_all では、紐づけを外した記録（TracksOriginalSong の after_destroy）が残らない。
  has_many :original_songs, through: :tracks_original_songs, dependent: :destroy

  has_many :apple_music_tracks, dependent: :destroy
  has_many :line_music_tracks, dependent: :destroy
  has_many :spotify_tracks, dependent: :destroy
  has_many :spotify_track_audio_features, dependent: :destroy
  has_many :ytmusic_tracks, dependent: :destroy

  belongs_to :album, foreign_key: :jan_code, primary_key: :jan_code, inverse_of: :tracks

  immutable_reference :jan_code
  validates :jan_code, presence: true
  validates :isrc, presence: true, uniqueness: { scope: :jan_code }

  %i[apple_music line_music spotify ytmusic].each do |service|
    scope :"missing_#{service}_tracks", -> { where.not(id: StreamingCatalog.tracks(service).select(:track_id)) }
  end
  scope :missing_original_songs, -> { where.missing(:original_songs) }
  scope :original_or_other, -> { where(id: original_or_other_track_ids) }
  scope :touhou_arrangements, -> { where.associated(:original_songs).where.not(id: original_or_other_track_ids).distinct }
  scope :is_touhou, -> { where(is_touhou: true) }
  scope :non_touhou, -> { where(is_touhou: false) }
  scope :jan, ->(jan) { where(jan_code: jan) }
  scope :isrc, ->(isrc) { find_by(isrc:) }
  scope :in_album_order, -> { reorder(*TrackAlbumOrder.orderings) }

  delegate :circle_name, :ytmusic_album_distributed_on, to: :album

  def album_name
    album.spotify_album&.name || album.apple_music_album&.name
  end

  def image_url
    spotify_track(album)&.image_url || apple_music_track(album)&.image_url || ytmusic_track(album)&.image_url || line_music_track(album)&.image_url || album.image_url
  end

  def name
    spotify_track(album)&.name || apple_music_track(album)&.name
  end

  def display_album_name
    album&.display_name || jan_code
  end

  def display_name
    album&.display_title_resolution&.display_track_name(self) || isrc
  end

  def display_title_source
    album&.display_title_source
  end

  def original_songs_count
    original_songs.size
  end

  def self.original_or_other_track_ids
    TracksOriginalSong
      .joins(:original_song)
      .where(original_songs: { title: ORIGINAL_OR_OTHER_TITLES })
      .select(:track_id)
  end

  def apple_music_track(album)
    current_track(album, :apple_music)
  end

  def line_music_track(album)
    current_track(album, :line_music)
  end

  def spotify_track(album)
    current_track(album, :spotify)
  end

  def ytmusic_track(album)
    current_track(album, :ytmusic)
  end

  private

  def current_track(album, service)
    return unless album && album.jan_code == jan_code

    edition = album.public_send("#{service}_album")
    return unless edition

    matches = public_send("#{service}_tracks").select { |record| StreamingCatalog.matches_edition?(record, edition, service) }
    matches.first if matches.one?
  end
end
