# frozen_string_literal: true

require 'active_support/core_ext/file/atomic'
require 'tmpdir'

class MusicExport
  FILES = %w[touhou_music_album_only touhou_music touhou_music_slim].freeze
  DIRECTORY = Pathname.new('tmp/export')

  class Conflict < StandardError; end

  def self.write(name, staging, &)
    directory = staging || DIRECTORY
    directory.mkpath
    check_audit!(directory) unless staging
    File.atomic_write(directory.join("#{name}.tsv").to_s, &)
  end

  def self.bundle
    DIRECTORY.mkpath
    Dir.mktmpdir('streaming-', DIRECTORY.to_s) do |path|
      staging = Pathname.new(path)
      # 生成中に別のワーカーが版を切り替えても、3ファイルは同じ状態から作る。
      options = Album.connection.transaction_open? ? {} : { isolation: :repeatable_read }
      Album.transaction(**options) do
        check_audit!(staging)
        FILES.each { |name| yield name, staging }
        verify!(staging)
      end
      staging.children.each { |file| file.rename(DIRECTORY.join(file.basename)) }
    end
  end

  def self.check_audit!(directory)
    audit = StreamingAudit.call
    blocked = audit.values_at(:holds, :ambiguous_tracks, :spotify_parent_conflicts, :parent_conflicts).any?(&:any?)
    raise Conflict, '採用保留または親子の矛盾があります。streaming:audit で確認してください。確認用は REVIEW=1 を指定します' if blocked && ENV['REVIEW'] != '1'

    File.atomic_write(directory.join('streaming_audit.json').to_s) { it.write(JSON.pretty_generate(audit)) }
  end

  def self.verify!(directory)
    albums, full, slim = FILES.zip([10, 24, 8]).map do |name, columns|
      rows = directory.join("#{name}.tsv").readlines(chomp: true).map { it.split("\t", -1) }
      raise Conflict, "#{name} の列数が不正です" unless rows.any? && rows.all? { it.size == columns }

      rows.drop(1)
    end
    urls = albums.to_h { |row| [row.first, row.values_at(3, 5, 7, 9)] }
    raise Conflict, 'アルバム一覧が一致しません' unless albums.size == urls.size && urls.keys == Album.unscoped.order(:jan_code).pluck(:jan_code)
    raise Conflict, '楽曲一覧が一致しません' unless full.size == slim.size && full.map { it.first(2) }.sort == Track.unscoped.pluck(:jan_code, :isrc).sort

    full.zip(slim).each do |row, short|
      next if urls[row.first] == row.values_at(7, 12, 17, 22) && row.values_at(3, 2, 13, 18, 8, 23) == short.values_at(0, 2, 4, 5, 6, 7)

      raise Conflict, "出力の不一致 #{row.first(2).join('/')}"
    end
  end

  AlbumRow = Data.define(:album) do
    delegate :jan_code, :circle_name, :spotify_album, :apple_music_album, :ytmusic_album, :line_music_album, to: :album

    def tracks
      rows = album.tracks.map do |track|
        TrackRow.new(
          track:,
          spotify: track.spotify_track(album),
          apple_music: track.apple_music_track(album),
          ytmusic: track.ytmusic_track(album),
          line_music: track.line_music_track(album)
        )
      end
      rows.sort_by do |row|
        [row.apple_music&.disc_number || row.spotify&.disc_number || 1, row.number || Float::INFINITY, row.track.isrc]
      end
    end
  end

  TrackRow = Data.define(:track, :spotify, :apple_music, :ytmusic, :line_music) do
    def number
      apple_music&.track_number || spotify&.track_number
    end
  end

  def self.albums(with_tracks: true)
    albums = Album.unscoped.includes(:circles, :spotify_album, :apple_music_album, :ytmusic_album, :line_music_album).order(jan_code: :asc)
    albums = albums.includes(tracks: %i[apple_music_tracks line_music_tracks spotify_tracks ytmusic_tracks]) if with_tracks
    albums.map { |album| AlbumRow.new(album:) }
  end
end
