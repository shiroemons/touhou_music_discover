# frozen_string_literal: true

require 'digest'

class SpotifyParentRepair
  Conflict = StreamingAlbumSelection::Conflict

  def initialize(album, target_id)
    @album = album
    @target_id = target_id
    @selection = StreamingAlbumSelection.new(album, :spotify)
  end

  def preview
    @before = @selection.snapshot
    @token = nil
    @source_id = @before.find { |_, row| row['status'] == 'selected' }&.first
    raise Conflict, '採用中の親と移動先を指定してください' if !@source_id || @target_id == @source_id

    @rows = SpotifyTrack.unscoped.where(spotify_album_id: @before.fetch(@source_id).fetch('id'))
                        .where("payload->'album'->>'id' = ?", @target_id).includes(:track).order(:id).to_a
    return if @rows.empty?

    raise Conflict, 'Spotifyのレート制限中です' if SpotifyRateLimit.current

    # 市場指定による再リンクを避け、API への問い合わせはロック取得前に完了する。
    @target = SpotifyApi::Album.find(@target_id)
    unless @target&.id == @target_id && @target.dig('external_ids', 'upc') == @album.jan_code &&
           @target.label == Album::TOUHOU_MUSIC_LABEL && @target.total_tracks.to_i.positive?
      raise Conflict, '移動先の外部ID・UPC・レーベル・曲数を確認できません'
    end

    listing = all_tracks
    verify_rows!(listing)
    plan = { jan: @album.jan_code, from: @source_id, to: @target_id, name: @target.name,
             total: listing.size, tracks: @rows.map { [it.id, it.spotify_id, it.isrc] } }
    @token = Digest::SHA256.hexdigest(JSON.generate([@before, plan, listing.keys]))
    plan.merge(token: @token)
  rescue *SpotifyRetry::RATE_LIMIT_ERRORS => e
    SpotifyRateLimit.record_from_error!(e, source: 'SpotifyParentRepair')
    raise
  end

  def apply!(token)
    raise Conflict, 'プレビューと適用内容が一致しません' unless @token && token == @token

    @album.with_lock do
      raise Conflict, '確認後に配信データが変わりました' unless @selection.snapshot(lock: true) == @before
      raise Conflict, '確認後にJANが変わりました' unless @target.dig('external_ids', 'upc') == @album.jan_code

      originals = Track.unscoped.where(id: @rows.map(&:track_id)).order(:id).lock.index_by(&:id)
      unchanged = @rows.all? { |row| originals.fetch(row.track_id).values_at(:jan_code, :isrc) == [@album.jan_code, row.isrc] }
      raise Conflict, '確認後に楽曲が変わりました' unless unchanged

      target = SpotifyAlbum.unscoped.find_by(spotify_id: @target_id) || SpotifyAlbum.save_album(@target)
      raise Conflict, '移動先が異なる作品または採用版です' unless target && target.album_id == @album.id && !target.active?
      raise Conflict, '移動先に同じ録音があります' if target.spotify_tracks.exists?(track_id: @rows.map(&:track_id))

      @rows.each { it.update!(spotify_album: target) }
      StreamingAlbumChange.create!(album: @album, service: 'spotify_parent', before_snapshot: @before,
                                   after_snapshot: @selection.snapshot, reason: "#{@source_id} → #{@target_id} へ #{@rows.size} 曲の親を修正")
    end
  end

  def self.undo!(history)
    raise Conflict, '親の変更履歴が必要です' unless history.service == 'spotify_parent'

    album = history.album
    selection = StreamingAlbumSelection.new(album, :spotify)
    album.with_lock do
      raise Conflict, '修正後に配信データが変わりました' unless selection.snapshot(lock: true) == history.after_snapshot

      # 新設された親は非採用のまま残し、元の楽曲UUIDを維持して所属だけを戻す。
      history.before_snapshot.each_value do |edition|
        id = edition.fetch('id')
        rows = SpotifyTrack.unscoped.where(id: edition.fetch('tracks').map(&:first)).where.not(spotify_album_id: id)
        rows.each { it.update!(spotify_album_id: id) }
      end
      StreamingAlbumChange.create!(album:, service: 'spotify_parent', before_snapshot: history.after_snapshot,
                                   after_snapshot: selection.snapshot, reason: "変更履歴 #{history.id} を取り消し")
    end
  end

  private

  def all_tracks
    items = []
    loop do
      page = SpotifyApi::Album.tracks(@target_id, limit: SpotifyClient::Album::LIMIT, offset: items.size)
      raise Conflict, '曲一覧のページが不正です' if page.empty? || page.offset != items.size || page.total != @target.total_tracks

      items.concat(page.items)
      break if page.last_page?

      raise Conflict, '曲数が一致しません' if items.size >= @target.total_tracks
    end
    listing = items.index_by(&:id)
    if listing.size != @target.total_tracks || listing.size != items.size ||
       items.any? { it.id.blank? || it.linked_from.present? }
      raise Conflict, '全曲のIDを確認できません'
    end

    listing
  end

  def verify_rows!(listing)
    full = SpotifyApi::Track.find_many(listing.keys).index_by(&:id)
    valid = listing.all? do |id, item|
      track = full[id]
      track && track.linked_from.blank? && track.dig('album', 'id') == @target_id && track.dig('external_ids', 'isrc').present? &&
        [track.disc_number, track.track_number] == [item.disc_number, item.track_number]
    end
    raise Conflict, '全曲の親・ISRC・曲順を確認できません' unless valid && full.size == listing.size

    @rows.each do |row|
      item = full[row.spotify_id]
      next if item && row.album_id == @album.id && row.track.jan_code == @album.jan_code &&
              row.payload['id'] == item.id && row.payload['linked_from'].blank? &&
              row.payload.dig('external_ids', 'isrc') == row.isrc && item.dig('external_ids', 'isrc') == row.isrc &&
              item.disc_number == row.disc_number && item.track_number == row.track_number

      raise Conflict, "移動対象の楽曲が一致しません #{row.id}"
    end
  end
end
