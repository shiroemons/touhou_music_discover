# frozen_string_literal: true

class MusicExport
  AlbumRow = Data.define(:album, :spotify_album, :apple_music_album, :ytmusic_album, :line_music_album) do
    delegate :jan_code, :circle_name, to: :album

    def tracks
      rows = album.tracks.map do |track|
        TrackRow.new(
          track:,
          spotify: spotify_track(track),
          apple_music: matching_track(track.apple_music_tracks, apple_music_album, :apple_music_album_id),
          ytmusic: matching_track(track.ytmusic_tracks, ytmusic_album, :ytmusic_album_id),
          line_music: matching_track(track.line_music_tracks, line_music_album, :line_music_album_id)
        )
      end
      rows.sort_by { |row| [row.number || Float::INFINITY, row.track.isrc] }
    end

    private

    def spotify_track(track)
      matching_track(track.spotify_tracks, spotify_album, :spotify_album_id) do |record|
        # 同じ外部キーに別の配信版のトラックが紐付いている場合は、取得時のアルバムIDを優先する。
        source_id = record.payload&.dig('album', 'id')
        if source_id == spotify_album.spotify_id
          2
        elsif source_id.blank?
          1
        else
          0
        end
      end
    end

    def matching_track(records, edition, foreign_key)
      return unless edition

      candidates = records.select { |record| record.album_id == album.id && record[foreign_key] == edition.id }
      return candidates.first if candidates.size < 2

      candidates.max_by { |record| [block_given? ? yield(record) : 0, record.url.present? ? 1 : 0, record.id] }
    end
  end

  TrackRow = Data.define(:track, :spotify, :apple_music, :ytmusic, :line_music) do
    def number
      apple_music&.track_number || spotify&.track_number
    end
  end

  def self.albums(with_tracks: true)
    albums = Album.unscoped.includes(:circles, :spotify_album).order(jan_code: :asc)
    albums = albums.includes(tracks: %i[apple_music_tracks line_music_tracks spotify_tracks ytmusic_tracks]) if with_tracks
    ids = albums.map(&:id)
    apple_music = editions(AppleMusicAlbum, :apple_music_tracks, ids)
    ytmusic = editions(YtmusicAlbum, :ytmusic_tracks, ids)
    line_music = editions(LineMusicAlbum, :line_music_tracks, ids)

    albums.map do |album|
      AlbumRow.new(album:, spotify_album: album.spotify_album, apple_music_album: apple_music[album.id],
                   ytmusic_album: ytmusic[album.id], line_music_album: line_music[album.id])
    end
  end

  # active 指定のないサービスは楽曲URLが揃った版を優先する。同数なら、メタデータ更新に
  # 左右されない登録日時とIDで決め、アルバムだけの出力でも同じ版を使う。
  def self.editions(model, association, ids)
    groups = model.unscoped.where(album_id: ids).group_by(&:album_id)
    duplicate_ids = groups.values.select { |records| records.size > 1 }.flatten.map(&:id)
    tracks = model.reflect_on_association(association)
    counts = tracks.klass.unscoped.where(tracks.foreign_key => duplicate_ids).where.not(url: [nil, ''])
                   .group(tracks.foreign_key).distinct.count(:track_id)
    groups.transform_values do |records|
      records.max_by { |record| [counts.fetch(record.id, 0), record.url.present? ? 1 : 0, record.created_at, record.id] }
    end
  end
  private_class_method :editions
end
