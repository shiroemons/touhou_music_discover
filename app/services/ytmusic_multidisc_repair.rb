# frozen_string_literal: true

# 旧取り込みで盤内曲番を通し曲番として保存したケースに限定する。
class YtmusicMultidiscRepair < YtmusicVideoRepair
  private

  def changes_for(album, items, rows, tracks, lock:)
    apple = multidisc_rows(album, :apple_music, items.size, lock:)
    spotify = multidisc_rows(album, :spotify, items.size, lock:)
    by_track = rows.index_by(&:track_id)
    first_disc = apple.take_while { it.disc_number == 1 }.map { by_track.fetch(it.track_id).video_id }
    apple.zip(spotify, items).filter_map do |am, sp, item|
      track = tracks.fetch(am.track_id)
      row = by_track.fetch(track.id)
      verify_recording!(am, sp, track, item)
      next if correct_position?(row, item, am, items, first_disc)

      [row, item, am.disc_number]
    end
  end

  def multidisc_rows(album, service, total, lock:)
    parent, rows = source_rows(album, service, lock:)
    ordered = YtmusicAlbum::Match.ordered_tracks(Array(rows), total)
    unless parent&.total_tracks == total && ordered.any? { it.disc_number.to_i > 1 } &&
           ordered.all? { |row| row.album_id == album.id && (service != :spotify || row.payload&.dig('album', 'id') == parent.spotify_id) }
      raise Conflict, "#{album.jan_code} #{service} の親・曲数・曲順を確認できません"
    end

    ordered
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
end
