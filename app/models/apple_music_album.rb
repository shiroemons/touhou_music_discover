# frozen_string_literal: true

class AppleMusicAlbum < ApplicationRecord
  include AffectsAlbumTitle
  include StreamingPayload

  include StreamingEdition

  immutable_reference :album_id
  validates :apple_music_id, presence: true
  # 一意制約導入前の重複整理では、同じIDの行を削除する前に属性を統合する。
  validates :apple_music_id, uniqueness: true, if: :will_save_change_to_apple_music_id?
  validates :name, :label, presence: true

  default_scope { includes(:album).order('albums.jan_code desc') }

  has_many :apple_music_tracks,
           -> { order(Arel.sql('apple_music_tracks.disc_number ASC, apple_music_tracks.track_number ASC')) },
           inverse_of: :apple_music_album,
           dependent: :destroy

  belongs_to :album, optional: true

  delegate :jan_code, :is_touhou, :circle_name, to: :album, allow_nil: true

  scope :apple_music_id, ->(apple_music_id) { find_by(apple_music_id:) }
  scope :is_touhou, -> { eager_load(:album).where(albums: { is_touhou: true }) }
  scope :non_touhou, -> { eager_load(:album).where(albums: { is_touhou: false }) }
  scope :missing_album, -> { where.missing(:album) }

  # rubocop:disable-next Style/NumericLiterals
  VARIOUS_ARTISTS_ALBUMS_IDS = [
    1437759828, # 東方インストバッカー
    1437759890, # オールナイト・オブ・ナイツ
    1582445297, # 東方ダンジョンダイブ (Original Sound Track)
    1583684648 # 東方オトハナビ
  ].freeze

  def self.save_album(am_album, expected_id: nil)
    return unless am_album.respond_to?(:record_label) && am_album.record_label == ::Album::TOUHOU_MUSIC_LABEL
    return if [am_album.id, am_album.upc, am_album.url, am_album.name, am_album.track_count].any?(&:blank?)
    return if expected_id && expected_id.to_s != am_album.id.to_s

    transaction do
      existing = unscoped.find_by(apple_music_id: am_album.id)
      next if existing && (existing.rejected? || existing.jan_code != am_album.upc)

      album = ::Album.find_or_create_by!(jan_code: am_album.upc)
      album.lock!
      edition = unscoped.find_or_initialize_by(apple_music_id: am_album.id)
      edition.album = album if edition.new_record?
      next if edition.rejected? || edition.album_id != album.id

      edition.update!(
        name: am_album.name,
        label: am_album.record_label,
        url: am_album.url,
        release_date: am_album.release_date,
        total_tracks: am_album.track_count,
        payload: am_album.as_json
      )
      edition
    end
  end

  def artist_name
    payload&.dig('attributes', 'artistName') || payload&.dig('attributes', 'artist_name')
  end

  def image_url
    payload&.dig('attributes', 'artwork', 'url')&.sub('{w}x{h}', '500x500').presence
  end
end
