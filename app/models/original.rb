# frozen_string_literal: true

class Original < ApplicationRecord
  self.primary_key = :code

  immutable_reference :code
  validates :code, presence: true, uniqueness: true
  validates :title, :original_type, :series_order, presence: true
  validate { errors.add(:short_title, :blank) if short_title.nil? }

  enum :original_type, {
    windows: 'windows',
    pc98: 'pc98',
    zuns_music_collection: 'zuns_music_collection',
    akyus_untouched_score: 'akyus_untouched_score',
    commercial_books: 'commercial_books',
    other: 'other'
  }

  TYPE_LABELS = {
    windows: '01. Windows作品',
    pc98: '02. PC-98作品',
    zuns_music_collection: "03. ZUN's Music Collection",
    akyus_untouched_score: "04. 幺樂団の歴史　～ Akyu's Untouched Score",
    commercial_books: '05. 商業書籍',
    other: '06. その他'
  }.freeze

  # 理由は OriginalSong と同じ。原曲ごとに押さえると、次の原曲に移ったときに順番が戻るので、全部の曲を先に押さえる。
  before_destroy { Track.where(id: song_assignments.select(:track_id)).order(:id).lock.load }

  has_many :original_songs, -> { order(Arel.sql('original_songs.track_number ASC')) },
           foreign_key: :original_code,
           inverse_of: :original,
           dependent: :destroy

  scope :original_song_non_duplicated, -> { includes(:original_songs).where(original_songs: { is_duplicate: false }) }

  def song_assignments = TracksOriginalSong.where(original_song_code: original_songs.reorder(nil).select(:code))
end
