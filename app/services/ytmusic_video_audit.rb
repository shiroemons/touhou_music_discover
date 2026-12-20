# frozen_string_literal: true

# 照合できない版も監査対象にする。同じ曲番の複数候補は配列で残し、後勝ちで上書きしない。
class YtmusicVideoAudit
  def initialize(edition)
    @edition = edition
    @rows = edition.ytmusic_tracks.to_a
    @items = YtMusic::Response.items(edition.payload, 'tracks')
    @match = YtmusicAlbum::Match.new(edition.album, edition.payload)
    @matched = @match.tracks
    @by_number = @items.group_by { it['track_number'] }
  end

  def call
    reasons = []
    reasons << @match.reason if @match.reason
    reasons << '曲数不一致' unless [@edition.total_tracks, @items.size, @rows.size].uniq.one?
    reasons << '曲番不一致' unless @rows.filter_map(&:track_number).sort == (1..@items.size).to_a
    reasons << '曲目・再生先が不完全' unless YtmusicAlbum::Match.valid_listing?(@items, @edition.total_tracks, @edition.playlist_url)
    ids = @rows.map(&:video_id)
    duplicates = ids.tally.select { |_, count| count > 1 }.keys
    reasons << '作品内の動画ID重複' if duplicates.any?
    differences = @rows.sort_by { |row| [row.track_number.to_i, row.id] }.filter_map { |row| difference(row, duplicates) }
    return if reasons.empty? && differences.empty?

    { jan: @edition.jan_code, browse_id: @edition.browse_id, status: @edition.selection_status, reasons:,
      total: @edition.total_tracks, payload_count: @items.size, row_count: @rows.size, duplicates:,
      missing_numbers: @by_number.keys - @rows.map(&:track_number), differences: }
  end

  private

  def difference(row, duplicates)
    items = @matched.key?(row.track_id) ? [@matched.fetch(row.track_id)] : @by_number.fetch(row.track_number, [])
    payload = row.payload.is_a?(Hash) ? row.payload : {}
    metadata_id = YtMusic::Response.value(row.video_metadata, String, 'video_id')
    reasons = []
    reasons << '重複動画' if duplicates.include?(row.video_id)
    reasons << '対応する曲目が一意でない' unless items.one?
    reasons << '他社の曲順と不一致' if @matched.any? && !@matched.key?(row.track_id)
    reasons << '動画情報が別動画' if metadata_id && metadata_id != row.video_id
    %w[video_id playlist_id url track_number].each do |key|
      values = [row[key], payload[key], *items.pluck(key)]
      reasons << key if values.any?(&:blank?) || values.uniq.many?
    end
    reasons << 'URL不正' if row.url != "https://music.youtube.com/watch?v=#{row.video_id}&list=#{row.playlist_id}"
    return if reasons.empty?

    disc, number = @match.positions[row.track_id]
    fields = %w[video_id playlist_id url track_number]
    { track_id: row.track_id, row_id: row.id, isrc: row.isrc, disc:, number:, reasons:,
      row: row.attributes.slice(*fields), track_payload: payload.slice(*fields), album_payload: items.map { it.slice(*fields) }, metadata_id: }
  end
end
