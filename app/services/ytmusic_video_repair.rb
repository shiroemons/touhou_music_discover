# frozen_string_literal: true

require 'digest'

# 通常取得では変更しない動画の差し替え。照合済みの保存曲目を基準に、確認後に動画情報を取得する。
class YtmusicVideoRepair
  Conflict = StreamingAlbumSelection::Conflict

  def initialize(jans, collector: DistributionDate::YtmusicCollector.new)
    @jans = jans.uniq.sort
    @collector = collector
    raise ArgumentError, '対象JANが必要です' if @jans.empty? || @jans.any?(&:blank?)
  end

  def preview
    build_plan(lock: false)
  end

  def apply!(token)
    plan = preview
    raise Conflict, 'プレビューと適用内容が一致しません' unless token == plan[:token]
    return 0 if plan[:changes].empty?

    metadata = @editions.to_h { |edition, changes| [edition.id, fetch_metadata(edition, changes)] }
    Album.transaction do
      raise Conflict, '確認後に配信データが変わりました' unless build_plan(lock: true) == plan

      @editions.each do |edition, changes|
        next if changes.empty?

        videos, entries = metadata.fetch(edition.id)
        changes.each do |row, item|
          row.assign_attributes(item.slice('video_id', 'playlist_id', 'url', 'track_number'))
          row.assign_attributes(name: item.fetch('title'), payload: item)
          raise Conflict, "動画の保存に失敗しました #{row.id}" unless row.update_video_metadata(videos.fetch(row.video_id))
        end
        edition.update!(distribution_track_metadata: entries)
        edition.recalculate_distribution!
      end
    end
    plan[:changes].size
  end

  private

  def build_plan(lock:)
    @editions = {}
    @versions = []
    changes = @jans.flat_map do |jan|
      album = Album.unscoped.lock(lock).find_by!(jan_code: jan)
      edition = StreamingCatalog.albums(:ytmusic).lock(lock).find_by!(album_id: album.id)
      raise Conflict, "#{jan} の配信日は手動で訂正されています" if edition.distribution_source == YtmusicAlbum::DISTRIBUTION_CORRECTED_SOURCE

      rows = YtmusicTrack.unscoped.where(ytmusic_album_id: edition.id).order(:id).lock(lock).to_a
      tracks = Track.unscoped.where(jan_code: jan).order(:id).lock(lock).index_by(&:id)
      items = edition.payload['tracks'] if edition.payload.is_a?(Hash)
      valid = edition.playlist_url.present? && YtmusicAlbum::Match.valid_listing?(items, edition.total_tracks, edition.playlist_url) &&
              rows.all? { it.album_id == album.id } && rows.size == items.size && rows.map(&:track_id).sort == tracks.keys.sort
      raise Conflict, "#{edition.browse_id} の曲目が不完全です" unless valid

      @versions << [album.id, edition.attributes, tracks.values.map { [it.id, it.isrc] }, rows.map(&:attributes)]
      @editions[edition] = {}
      changes_for(album, items, rows, tracks, lock:).map do |row, item, disc|
        track = tracks.fetch(row.track_id)
        @editions[edition][row] = item
        { jan:, browse_id: edition.browse_id, track_id: track.id, isrc: track.isrc, row_id: row.id, disc:,
          from: row.track_number, to: item['track_number'], old_id: row.video_id, video_id: item['video_id'],
          old_payload_id: row.payload&.dig('video_id'), old_playlist_id: row.playlist_id, playlist_id: item['playlist_id'],
          old_name: row.name, name: item['title'], old_url: row.url, url: item['url'] }
      end
    end
    { changes:, token: Digest::SHA256.hexdigest(JSON.generate([self.class.name, @jans, @versions, changes])) }
  end

  def changes_for(album, items, rows, tracks, lock:)
    %i[apple_music spotify].each { |service| source_rows(album, service, lock:) }
    match = YtmusicAlbum::Match.new(album, album.ytmusic_album.payload)
    matched = match.tracks
    raise Conflict, "#{album.jan_code} #{match.reason}" if matched.empty?

    valid = rows.filter_map(&:track_number).sort == (1..items.size).to_a && matched.keys.sort == tracks.keys.sort
    raise Conflict, "#{album.jan_code} の曲番が重複・欠落しています" unless valid

    multidisc = match.positions.values.any? { |disc, _| disc > 1 }
    rows.sort_by(&:track_number).filter_map do |row|
      item = matched.fetch(row.track_id)
      raise Conflict, "#{row.id} の曲順・ISRCを検証できません" if item['track_number'] != row.track_number || tracks.fetch(row.track_id).isrc.blank?
      next if row.matches_video?(item) && (!row.video_metadata || row.video_metadata['video_id'] == row.video_id)

      disc = match.positions.fetch(row.track_id).first
      # 通常の YouTube で確認済みの先頭盤の別 ID は、曲順の照合だけでは置換できない。
      raise Conflict, "#{row.id} は先頭盤の別動画です。配信版を個別に確認してください" if multidisc && disc == 1 && row.video_id != item['video_id']

      [row, item, disc]
    end
  end

  def source_rows(album, service, lock:)
    parent = StreamingCatalog.albums(service).lock(lock).find_by(album_id: album.id)
    return unless parent

    model = service == :apple_music ? AppleMusicTrack : SpotifyTrack
    rows = model.unscoped.where("#{service}_album_id" => parent.id).order(:id).lock(lock).to_a
    @versions << [parent.attributes, rows.map(&:attributes)]
    [parent, rows]
  end

  def fetch_metadata(edition, changes)
    return if changes.empty?

    cached = Array(edition.distribution_track_metadata).index_by { it['video_id'] }
    changed_ids = changes.values.pluck('video_id')
    videos = {}
    entries = edition.payload.fetch('tracks').map do |item|
      id = item.fetch('video_id')
      number = item.fetch('track_number')
      entry = cached[id]
      next entry if changed_ids.exclude?(id) && entry && !entry['degraded'] && entry['published_on'].present? && entry['track_number'] == number

      video, metadata = @collector.verified_metadata(video_id: id, track_number: number)
      raise Conflict, "動画メタデータを確認できません #{id}" unless video && metadata

      videos[id] = video
      metadata
    end
    [videos, entries]
  end
end
