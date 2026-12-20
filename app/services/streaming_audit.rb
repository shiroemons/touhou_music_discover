# frozen_string_literal: true

class StreamingAudit
  SPOTIFY_KEYS = %i[jan track_id isrc parent track source].freeze

  def self.call
    shared = YtmusicAlbum.unscoped.group(:browse_id).having('COUNT(*) > 1').pluck(:browse_id)
    suspect = youtube_title_conflicts
    holds = []
    issues = %w[apple_music ytmusic].flat_map do |service|
      model, external_id, _, _, track_key = StreamingAlbumSelection::SERVICES.fetch(service)
      scope = model.unscoped.where.not(album_id: nil)
      ids = scope.group(:album_id).having('COUNT(*) > 1 OR NOT bool_or(selection_status = ?)', 'selected').pluck(:album_id)
      holds.concat(scope.where.not(album_id: scope.selected.select(:album_id)).joins(:album).distinct.pluck('albums.jan_code').map { |jan| [jan, service] })
      ids |= scope.where(browse_id: shared + suspect).pluck(:album_id) if service == 'ytmusic'
      association = :"#{service}_tracks"
      scope.where(album_id: ids).includes(:album, association => :track).map do |record|
        tracks = record.public_send(association).sort_by { it.track_number.to_i }.map do |row|
          { track_id: row.track_id, isrc: row.isrc, number: row.track_number, name: row.name, external_id: row[track_key] }
        end
        { jan: record.jan_code, service:, external_id: record[external_id], name: record.name, artist: record.artist_name,
          tracks:, count: tracks.size, title_conflict: service == 'ytmusic' && suspect.include?(record.browse_id),
          status: record.selection_status, reason: record.selection_reason, shared: service == 'ytmusic' && shared.include?(record.browse_id) }
      end
    end
    conflicts = SpotifyTrack.unscoped.joins(:spotify_album, :track)
                            .where("spotify_tracks.payload->'album'->>'id' <> spotify_albums.spotify_id")
                            .pluck('tracks.jan_code', 'tracks.id', 'tracks.isrc', 'spotify_albums.spotify_id', 'spotify_tracks.spotify_id',
                                   Arel.sql("spotify_tracks.payload->'album'->>'id'"))
    parent_conflicts = []
    ambiguous = %i[spotify apple_music ytmusic line_music].flat_map do |service|
      rows = StreamingCatalog.albums(service).klass.reflect_on_association(:"#{service}_tracks").klass.unscoped
      table = rows.klass.arel_table
      parent = StreamingCatalog.albums(service).klass.arel_table
      inconsistent = rows.joins(:track, :album, :"#{service}_album")
                         .where(table[:album_id].not_eq(parent[:album_id]).or(Track.arel_table[:jan_code].not_eq(Album.arel_table[:jan_code])))
      parent_conflicts.concat(inconsistent.pluck(table[:id], table[:track_id]).map { |id, track| [service, id, track] })
      rows = rows.matching_album if service == :spotify
      rows.where("#{service}_album_id": StreamingCatalog.albums(service).select(:id))
          .group(:track_id).having('COUNT(*) > 1').count.map { |id, count| [service, id, count] }
    end
    {
      holds: holds.sort, ambiguous_tracks: ambiguous.sort, parent_conflicts: parent_conflicts.sort,
      editions: issues.sort_by { |row| row.values_at(:jan, :service, :external_id) },
      spotify_parent_conflicts: conflicts.sort.map do |row|
        SPOTIFY_KEYS.zip(row).to_h
      end,
      spotify_inactive: SpotifyAlbum.unscoped.inactive.count,
      youtube_video_conflicts: youtube_video_conflicts,
      shared_youtube_videos: YtmusicTrack.unscoped.group(:video_id).having('COUNT(*) > 1').count.size
    }
  end

  def self.youtube_video_conflicts
    issues = []
    scope = YtmusicAlbum.unscoped.includes(ytmusic_tracks: :track,
                                           album: { apple_music_album: { apple_music_tracks: :track }, spotify_album: { spotify_tracks: :track } })
    scope.find_each(batch_size: 100) do |edition|
      report = YtmusicVideoAudit.new(edition).call
      issues << report if report
    end
    issues.sort_by { it.values_at(:jan, :browse_id) }
  end

  # 客演・翻訳の表記揺れがあるため、単独候補の比較結果は自動却下には使わない。
  def self.youtube_title_conflicts
    YtmusicAlbum.connection.select_values(<<~SQL.squish)
      SELECT y.browse_id FROM ytmusic_albums y
      JOIN ytmusic_tracks yt ON yt.ytmusic_album_id = y.id
      JOIN apple_music_tracks am ON am.track_id = yt.track_id
      JOIN apple_music_albums a ON a.id = am.apple_music_album_id AND a.selection_status = 'selected'
      GROUP BY y.id
      HAVING COUNT(*) FILTER (WHERE position(lower(y.payload->'artists'->0->>'name') in lower(am.artist_name)) > 0) = 0
      AND COUNT(*) FILTER (WHERE lower(regexp_replace(normalize(yt.name,NFKC),'( *[(（].*|[[:space:][:punct:]])','','g'))
        = lower(regexp_replace(normalize(am.name,NFKC),'( *[(（].*|[[:space:][:punct:]])','','g'))) * 4 < COUNT(*)
    SQL
  end
end
