# frozen_string_literal: true

class YtmusicTrack < ApplicationRecord
  include AffectsAlbumTitle
  include StreamingPayload

  include StreamingTrackParent

  check_parent :ytmusic_album
  validates :track_id, uniqueness: { scope: :ytmusic_album_id }
  validates :name, :video_id, presence: true
  validates :playlist_id, presence: true, if: :will_save_change_to_video_id?

  default_scope { includes(:album).order('albums.jan_code desc').order(track_number: :asc) }

  belongs_to :album
  belongs_to :ytmusic_album
  belongs_to :track

  delegate :jan_code, :is_touhou, :circle_name, to: :album, allow_nil: true
  delegate :isrc, to: :track, allow_nil: true
  delegate :image_url, to: :ytmusic_album, allow_nil: true

  scope :video_id, ->(video_id) { find_by(video_id:) }
  scope :album_browse_id, ->(browse_id) { eager_load(:ytmusic_album).where(ytmusic_album: { browse_id: }) }
  scope :is_touhou, -> { eager_load(:track).where(tracks: { is_touhou: true }) }
  scope :non_touhou, -> { eager_load(:track).where(tracks: { is_touhou: false }) }
  scope :video_metadata_missing, -> { where(video_fetched_at: nil) }

  def self.fetch_tracks(progress_callback: nil)
    album_ids = Album.pluck(:id)
    total_count = album_ids.size
    progress_callback&.call(
      current: 0,
      total: total_count,
      message: 'YouTube Musicトラックを取得しています',
      reset: true
    )

    processed_count = 0
    batch_size = 1000
    album_ids.each_slice(batch_size) do |ids|
      finish_callback = lambda do |album, _index, _result|
        processed_count += 1
        progress_callback&.call(
          current: processed_count,
          total: total_count,
          message: "YouTube Musicトラックを処理しています: #{album.jan_code}"
        )
      end

      Album.includes(ytmusic_album: :ytmusic_tracks, spotify_album: { spotify_tracks: :track },
                     apple_music_album: { apple_music_tracks: :track }).where(id: ids).then do |records|
        ParallelRunner.each(records, workers: :ytmusic, finish: finish_callback) do |r|
          process_album(r)
        end
      end
    end
  end

  def self.process_album(album)
    ytm_album = album.ytmusic_album
    return unless ytm_album&.selected?

    matched = matched_videos(album, ytm_album)
    return if matched.empty?

    existing = ytm_album.ytmusic_tracks.to_a
    return if existing.size == matched.size && existing.all? { |row| row.album_id == album.id && row.matches_video?(matched[row.track_id]) }

    ytm_album.with_lock do
      next unless ytm_album.selected? && ytm_album.album_id == album.id

      matched_videos(ytm_album.album, ytm_album).each do |track_id, video|
        persist_video(ytm_album, track_id, video)
      end
    end
  end

  def self.save_track(album_id, track_id, ytm_album, ytm_track)
    ytm_album.with_lock do
      next if ytm_album.album_id != album_id || !ytm_album.selected?

      matched = matched_videos(ytm_album.album, ytm_album)
      next unless matched[track_id] && matched[track_id] == ytm_track

      persist_video(ytm_album, track_id, ytm_track)
    end
  end

  def self.matched_videos(album, edition)
    match = YtmusicAlbum::Match.new(album, edition.payload)
    matched = match.tracks
    return matched if YtmusicAlbum::Match.valid_listing?(matched.values, edition.total_tracks, edition.playlist_url)

    Rails.logger.warn "YouTube Music #{album.jan_code} 保留 #{match.reason || '曲数・再生先が不完全'}"
    {}
  end
  private_class_method :matched_videos

  def self.persist_video(edition, track_id, video)
    video_id, playlist_id, url = video.values_at('video_id', 'playlist_id', 'url')
    row = unscoped.find_or_initialize_by(ytmusic_album_id: edition.id, track_id:)
    if row.persisted?
      return row.update_track(video)
    elsif unscoped.exists?(ytmusic_album_id: edition.id, video_id:)
      Rails.logger.warn "YouTube Music #{edition.browse_id} 保留 #{video_id} は別の曲に登録済み"
      return
    end

    row.update!(album_id: edition.album_id, video_id:, playlist_id:, url:, name: video['title'],
                track_number: video['track_number'], payload: video)
  end
  private_class_method :persist_video

  def matches_video?(video)
    fields = %w[video_id playlist_id url title track_number]
    video && video_id == video['video_id'] && playlist_id == video['playlist_id'] &&
      url == video['url'] && name == video['title'] && track_number == video['track_number'] &&
      payload.is_a?(Hash) && payload.values_at(*fields) == video.values_at(*fields)
  end

  def update_track(ytm_track)
    return false unless ytmusic_album.selected? && ytmusic_album.album_id == album_id && track.jan_code == jan_code

    items = ytmusic_album.payload&.dig('tracks')
    return false unless YtmusicAlbum::Match.valid_listing?(items, ytmusic_album.total_tracks, ytmusic_album.playlist_url)
    return false unless items.include?(ytm_track)

    if video_id != ytm_track['video_id'] || playlist_id != ytm_track['playlist_id'] || track_number != ytm_track['track_number'] ||
       (payload.is_a?(Hash) && payload['video_id'].present? && payload['video_id'] != video_id)
      Rails.logger.warn "YouTube Music #{id} 保留 登録済み動画・曲番と取得内容が不一致"
      return false
    end

    update(
      name: ytm_track['title'],
      url: ytm_track['url'],
      track_number: ytm_track['track_number'],
      payload: ytm_track
    )
  end

  # YtMusic::Videoから取得した動画メタデータをトラックへ保存する。HTTPはこのメソッドの外で完結させる。
  def update_video_metadata(video)
    update(
      published_on: video.publish_date,
      uploaded_on: video.upload_date,
      original_released_on: video.release_date,
      provided_by: video.provided_by,
      art_track: video.art_track?,
      video_metadata: video.metadata,
      video_fetched_at: Time.current
    )
  end

  def artist_name
    payload['artists']&.map { it['name'] }&.join(' / ')
  end

  # rubocop:disable Naming/PredicateMethod -- DistributionTrackMetadataRecord#degraded（Structのメンバ）と
  # 同じ名前・同じ呼び出し方（track.degraded）で揃えるため、あえて`?`を付けない。
  # ytmusic_tracksの行は縮退した動画の取得結果を保持しない
  # (縮退時はcollect_videosがupdate_video_metadataを呼ばないため)。
  # distribution_track_metadataが無い場合のフォールバック集計(source_of_truth: track_rows)で
  # DistributionCalculatorがtrack.degradedを呼べるよう、DistributionTrackMetadataRecordと
  # インターフェースを合わせるための読み取り専用メソッド。常にfalseを返す。
  def degraded
    false
  end
  # rubocop:enable Naming/PredicateMethod
end
