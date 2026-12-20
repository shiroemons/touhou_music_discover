# frozen_string_literal: true

require 'digest'

# 旧取り込みで盤内曲番を通し曲番として保存したケースに限定する。
# 通常の取り込みでは既存の動画IDを変更しない。
class YtmusicMultidiscRepair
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
      items = Array(edition.payload&.dig('tracks'))
      verify_listing!(edition, items, rows, tracks)
      apple = source_rows(album, :apple_music, items.size, lock:)
      spotify = source_rows(album, :spotify, items.size, lock:)
      @versions << [edition.id, edition.updated_at.iso8601(6), items, rows.map { [it.id, it.updated_at.iso8601(6), it.video_id] }]
      @editions[edition] = {}
      by_track = rows.index_by(&:track_id)
      first_disc = apple.take_while { it.disc_number == 1 }.map { by_track.fetch(it.track_id).video_id }
      apple.zip(spotify, items).filter_map do |am, sp, item|
        track = tracks.fetch(am.track_id)
        row = by_track.fetch(track.id)
        verify_recording!(am, sp, track, item)
        next if correct_position?(row, item, am, items, first_disc)

        @editions[edition][row] = item
        { jan:, browse_id: edition.browse_id, track_id: track.id, isrc: track.isrc, row_id: row.id, disc: am.disc_number,
          from: row.track_number, to: item['track_number'], old_id: row.video_id, video_id: item['video_id'],
          old_name: row.name, name: item['title'], old_url: row.url, url: item['url'] }
      end
    end
    { changes:, token: Digest::SHA256.hexdigest(JSON.generate([@jans, @versions, changes])) }
  end

  def source_rows(album, service, total, lock:)
    parent = StreamingCatalog.albums(service).lock(lock).find_by!(album_id: album.id)
    model = service == :apple_music ? AppleMusicTrack : SpotifyTrack
    rows = model.unscoped.where("#{service}_album_id" => parent.id).order(:id).lock(lock).to_a
    @versions << [parent.id, parent.updated_at.iso8601(6), rows.map { [it.id, it.updated_at.iso8601(6)] }]
    ordered = YtmusicAlbum::Match.ordered_tracks(rows, total)
    unless parent.total_tracks == total && ordered.any? { it.disc_number.to_i > 1 } &&
           ordered.all? { |row| row.album_id == album.id && (service != :spotify || row.payload&.dig('album', 'id') == parent.spotify_id) }
      raise Conflict, "#{album.jan_code} #{service} の親・曲数・曲順を確認できません"
    end

    ordered
  end

  def verify_listing!(edition, items, rows, tracks)
    playlist = items.first&.dig('playlist_id')
    valid = playlist.present? && edition.playlist_url == "https://music.youtube.com/playlist?list=#{playlist}" &&
            items.size == edition.total_tracks && rows.size == items.size && rows.all? { it.album_id == edition.album_id } &&
            rows.map(&:track_id).sort == tracks.keys.sort && items.pluck('video_id').compact_blank.uniq.size == items.size &&
            items.pluck('track_number') == (1..items.size).to_a && items.all? do |item|
              item['playlist_id'] == playlist && item['url'] == "https://music.youtube.com/watch?v=#{item['video_id']}&list=#{playlist}"
            end
    raise Conflict, "#{edition.browse_id} の曲目が不完全です" unless valid
  end

  def verify_recording!(apple, spotify, track, item)
    title = normalize(item['title'])
    duration = item['duration_seconds'].to_i * 1000
    same = apple.values_at(:track_id, :disc_number, :track_number) == spotify.values_at(:track_id, :disc_number, :track_number) &&
           track.isrc.present? && apple.payload&.dig('attributes', 'isrc') == track.isrc && spotify.payload&.dig('external_ids', 'isrc') == track.isrc &&
           title.present? && [apple, spotify].any? { normalize(it.name) == title } && duration.positive? &&
           [apple, spotify].all? { it.duration_ms && (it.duration_ms - duration).abs <= 1000 }
    raise Conflict, "#{track.isrc} の録音・曲順・曲名・曲長が一致しません" unless same
  end

  def normalize(title)
    YtmusicAlbum.normalize_ytmusic_text(title).gsub(/[[:space:][:punct:]・〜～、＆]/, '')
  end

  def correct_position?(row, item, source, items, first_disc)
    number = source.track_number
    url = "https://music.youtube.com/watch?v=#{row.video_id}&list=#{row.playlist_id}"
    raise Conflict, "#{row.id} の登録URLが曲目と一致しません" unless row.playlist_id == item['playlist_id'] && row.url == url

    # 通常のYouTubeとMusicで同じ曲に別IDが付く場合がある。先頭盤の同名曲は維持する。
    same_name = source.disc_number == 1 && normalize(row.name) == normalize(item['title'])
    return true if row.track_number == item['track_number'] && (row.video_id == item['video_id'] || same_name)

    old_ids = [items.fetch(number - 1)['video_id'], first_disc[number - 1]].compact_blank
    return false if source.disc_number > 1 && number < item['track_number'] && row.track_number == number && old_ids.include?(row.video_id)

    raise Conflict, "#{row.id} は盤内曲番による誤対応ではありません"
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
