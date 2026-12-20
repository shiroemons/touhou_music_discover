# frozen_string_literal: true

class Album < ApplicationRecord
  default_scope { order(jan_code: :desc) }
  TOUHOU_MUSIC_LABEL = '東方同人音楽流通'
  TITLE_SOURCE_OPTIONS = %w[spotify apple_music ytmusic line_music].freeze

  has_many :circles_albums, dependent: :destroy
  has_many :streaming_album_changes, dependent: :restrict_with_exception
  has_many :circles, through: :circles_albums
  has_many :tracks, foreign_key: :jan_code, primary_key: :jan_code, inverse_of: :album, dependent: :destroy
  has_many :apple_music_tracks, -> { order(Arel.sql('apple_music_tracks.disc_number ASC, apple_music_tracks.track_number ASC')) }, inverse_of: :album, dependent: :destroy
  has_many :line_music_tracks, -> { order(Arel.sql('line_music_tracks.disc_number ASC, line_music_tracks.track_number ASC')) }, inverse_of: :album, dependent: :destroy
  has_many :spotify_tracks, -> { order(Arel.sql('spotify_tracks.disc_number ASC, spotify_tracks.track_number ASC')) }, inverse_of: :album, dependent: :destroy
  has_many :spotify_albums, dependent: :destroy
  has_many :ytmusic_tracks, -> { order(Arel.sql('ytmusic_tracks.track_number ASC')) }, inverse_of: :album, dependent: :destroy

  has_many :apple_music_albums, dependent: :destroy
  has_many :ytmusic_albums, dependent: :destroy
  has_one :apple_music_album, -> { selected }, inverse_of: :album, dependent: nil
  has_one :spotify_album, -> { where(active: true) }, inverse_of: :album, dependent: nil
  has_one :line_music_album, dependent: :destroy
  has_one :ytmusic_album, -> { selected }, inverse_of: :album, dependent: nil

  immutable_reference :jan_code
  validates :jan_code, presence: true, uniqueness: true
  validates :title_source_override, inclusion: { in: TITLE_SOURCE_OPTIONS }, allow_blank: true

  common_columns = %i[name url release_date total_tracks payload]
  delegate :apple_music_id, :label, *common_columns, to: :apple_music_album, allow_nil: true, prefix: true
  delegate :spotify_id, :label, *common_columns, to: :spotify_album, allow_nil: true, prefix: true
  delegate :line_music_id, *common_columns, to: :line_music_album, allow_nil: true, prefix: true
  delegate :browse_id, :name, :url, :total_tracks, :payload, :distributed_on, to: :ytmusic_album, allow_nil: true, prefix: true

  scope :missing_circles, -> { where.missing(:circles) }
  scope :missing_apple_music_album, -> { where.missing(:apple_music_album) }
  scope :missing_spotify_album, -> { where.missing(:spotify_album) }
  scope :missing_line_music_album, -> { where.missing(:line_music_album) }
  scope :missing_ytmusic_album, -> { where.missing(:ytmusic_album) }
  scope :is_touhou, -> { where(is_touhou: true) }
  scope :non_touhou, -> { where(is_touhou: false) }
  scope :jan, ->(jan) { find_by(jan_code: jan) }

  # Albumに紐づくTrackのうち、original_songsが紐づいていないものが1つでも存在するAlbumを絞り込みます
  scope :tracks_missing_original_songs, lambda {
    where(jan_code: Track.missing_original_songs.select(:jan_code))
  }

  # 一覧で display_name を1枚ずつ解決すると問い合わせが枚数に比例するため、まとめて解決しておく。
  def self.preload_display_titles(albums)
    resolutions = AlbumTitleResolver.for_many(albums)
    albums.each { |album| album.cache_display_title_resolution(resolutions.fetch(album.id)) }
  end

  def circle_name
    circles&.map(&:name)&.join(' / ')
  end

  def image_url
    preferred = display_title_source
    ([preferred] + AlbumTitleResolver::SERVICE_PRIORITY.keys).compact.uniq.each do |service|
      image = public_send("#{service}_album")&.image_url
      return image if image.present?
    end
    nil
  end

  def display_title_resolution
    return @display_title_resolution_cache.last if @display_title_resolution_cache&.first == display_title_cache_key

    cache_display_title_resolution(AlbumTitleResolver.for(self))
  end

  def reload(...)
    @display_title_resolution_cache = nil
    super
  end

  def cache_display_title_resolution(resolution)
    cache_key = display_title_cache_key
    stale = @display_title_resolution_cache && @display_title_resolution_cache.first != cache_key
    AlbumTitleResolver::SERVICE_PRIORITY.each_key { |service| association(:"#{service}_album").reset } if stale
    @display_title_resolution_cache = [cache_key, resolution]
    resolution
  end

  def display_name
    display_title_resolution.display_album_name
  end

  def display_title_source
    display_title_resolution.source
  end

  def display_title_source_override?
    title_source_override.present?
  end

  private

  def display_title_cache_key
    versions = AffectsAlbumTitle::Revisions.instance
    [title_source_override, updated_at, versions.version(id), versions.version(jan_code)]
  end
end
