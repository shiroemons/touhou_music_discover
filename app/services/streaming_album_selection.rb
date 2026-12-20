# frozen_string_literal: true

class StreamingAlbumSelection
  class Conflict < StandardError; end

  SERVICES = {
    'apple_music' => [AppleMusicAlbum, :apple_music_id, AppleMusicTrack, :apple_music_album_id, :apple_music_id],
    'ytmusic' => [YtmusicAlbum, :browse_id, YtmusicTrack, :ytmusic_album_id, :video_id],
    'spotify' => [SpotifyAlbum, :spotify_id, SpotifyTrack, :spotify_album_id, :spotify_id]
  }.freeze

  def initialize(album, service)
    @album = album
    @service = service.to_s
    @model, @external_id, @tracks, @parent_key, @track_key = SERVICES.fetch(@service)
  end

  def snapshot(lock: false)
    editions = @model.unscoped.where(album_id: @album.id).order(:id).lock(lock).to_a
    tracks = @tracks.unscoped.where(@parent_key => editions.map(&:id)).order(:id).lock(lock).group_by { |row| row[@parent_key] }
    editions.to_h do |edition|
      children = tracks.fetch(edition.id, [])
      [edition[@external_id], {
        'id' => edition.id, 'name' => edition.name, 'url' => edition.url, 'status' => status(edition),
        'updated_at' => edition.updated_at.iso8601(6),
        'tracks' => children.map { |row| [row.id, row.track_id, row[@track_key], row.updated_at.iso8601(6)] }
      }]
    end
  end

  def apply!(statuses:, reason:, expected:, action_run_id: nil)
    raise Conflict, '変更理由が必要です' if reason.blank?

    @album.with_lock do
      before = snapshot(lock: true)
      raise Conflict, '確認後に配信データが変わりました。再確認してください' unless expected == before

      changes = statuses.stringify_keys
      raise Conflict, '対象の配信版がありません' unless (changes.keys - before.keys).empty?

      desired = before.transform_values { |row| row.fetch('status') }.merge(changes)
      allowed = @service == 'spotify' ? %w[selected candidate] : %w[selected candidate rejected]
      raise Conflict, '配信版の状態が不正です' unless (desired.values - allowed).empty?
      raise Conflict, '採用できるのは1件までです' if desired.values.count('selected') > 1
      raise Conflict, 'Spotifyの採用版が必要です' if @service == 'spotify' && !desired.value?('selected')

      changes.delete_if { |key, value| before.fetch(key).fetch('status') == value }
      next if changes.empty?

      validate_spotify!(before.fetch(desired.key('selected')).fetch('id')) if @service == 'spotify'
      # 部分一意制約があるため旧版の解除を先に行う。
      changes.sort_by { |_, value| value == 'selected' ? 1 : 0 }.each do |key, value|
        edition = @model.unscoped.find(before.fetch(key).fetch('id'))
        if @service == 'spotify'
          edition.update!(active: value == 'selected')
        else
          edition.update!(selection_status: value, selection_reason: reason, reviewed_at: Time.current)
        end
      end
      @album.update!(updated_at: Time.current)
      StreamingAlbumChange.create!(album: @album, service: @service, reason:, action_run_id:,
                                   before_snapshot: before, after_snapshot: snapshot)
    end
  end

  private

  def validate_spotify!(id)
    edition = SpotifyAlbum.unscoped.find(id)
    rows = edition.spotify_tracks.includes(:track).to_a
    return if edition.total_tracks.to_i.positive? && rows.map(&:track_id).uniq.size == rows.size && edition.edition_complete?

    raise Conflict, 'Spotifyの採用先の全曲と親ID・ISRCを確認できません'
  end

  def status(edition)
    return edition.selection_status unless @service == 'spotify'

    edition.active? ? 'selected' : 'candidate'
  end
end
