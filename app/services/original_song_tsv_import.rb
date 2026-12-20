# frozen_string_literal: true

require 'csv'
require 'json'

class OriginalSongTsvImport
  MAX_BYTES = 64.megabytes
  MAX_ROWS = 100_000
  MAX_FIELD_SIZE = 64.kilobytes
  GITHUB_URL = 'https://raw.githubusercontent.com/shiroemons/touhou_streaming_with_original_songs/main/touhou_music_with_original_songs.tsv'

  class InvalidInput < StandardError; end

  Row = Data.define(:number, :jan, :isrc, :titles, :codes)
  Assignment = Data.define(:row, :track_id, :before_codes, :after_codes)
  Result = Data.define(:rows, :updated_tracks) do
    def message
      "#{rows}行を検証し、#{updated_tracks}曲の原曲を更新しました。"
    end
  end

  def self.from_file(path, &)
    new(File.binread(path, MAX_BYTES + 1)).call(&)
  end

  def self.from_github(token:, &)
    raise InvalidInput, 'GITHUB_TOKEN を設定してください。' if token.blank?

    body = +''.b
    response = ExternalApi::Connection.build(:github).get(GITHUB_URL) do |request|
      request.headers['Authorization'] = "token #{token}"
      request.options.on_data = lambda do |chunk, size, _env|
        # 再試行時は前回の途中データを破棄する。
        body.clear if size == chunk.bytesize
        validate_size!(size)
        body << chunk.b
      end
    end
    raise InvalidInput, "GitHubからTSVを取得できませんでした (HTTP #{response.status})" unless response.status == 200

    new(body).call(&)
  end

  def self.validate_size!(size)
    raise InvalidInput, "TSVのサイズが#{MAX_BYTES}バイトを超えています。" if size > MAX_BYTES
  end

  def self.export_codes(songs)
    JSON.generate(songs.map(&:code).sort) if songs.any?
  end

  def initialize(data)
    self.class.validate_size!(data.bytesize)
    @data = data.dup.force_encoding(Encoding::UTF_8)
    raise InvalidInput, 'TSVはUTF-8で保存してください。' unless @data.valid_encoding? && @data.exclude?("\0")
  end

  def call
    rows = parse_rows
    songs_by_code = OriginalSong.all.index_by(&:code)
    titles = songs_by_code.values.reject(&:is_duplicate).map { |song| [title_parts(song.title), song.code] }.group_by { |parts, _| parts.first }
    tracks = rows.map(&:jan).uniq.each_slice(1000).flat_map do |jans|
      Track.where(jan_code: jans).preload(:original_songs).to_a
    end
    tracks_by_key = tracks.index_by { |track| [track.jan_code, track.isrc] }

    assignments = build_assignments(rows, songs_by_code, titles, tracks_by_key)
    changes = assignments.reject { |assignment| assignment.before_codes == assignment.after_codes }
    yield 0, changes.size if block_given?
    updated = apply_assignments(assignments, changes, songs_by_code) do |current, total|
      yield current, total if block_given?
    end
    Result.new(rows: rows.size, updated_tracks: updated)
  rescue CSV::MalformedCSVError => e
    raise InvalidInput, "TSVの形式が不正です: #{e.message}"
  end

  private

  def parse_rows
    csv = CSV.new(@data.delete_prefix("\uFEFF"), col_sep: "\t", max_field_size: MAX_FIELD_SIZE)
    headers = csv.shift&.map { |header| header.to_s.strip }
    validate_headers!(headers)

    rows = []
    csv.each.with_index(2) do |values, number|
      raise InvalidInput, "TSVは#{MAX_ROWS}行まで取り込めます。" if rows.size >= MAX_ROWS

      fail_row!(number, '列数がヘッダーと一致しません。') if values.size != headers.size

      row = headers.zip(values).to_h
      jan = row['jan'].to_s.strip
      jan_code = row['jan_code'].to_s.strip
      isrc = row['isrc'].to_s.strip
      fail_row!(number, 'janとjan_codeが一致しません。') if headers.include?('jan') && headers.include?('jan_code') && jan != jan_code

      jan = jan_code if jan.empty?
      fail_row!(number, 'JANまたはISRCが空欄です。') if jan.empty? || isrc.empty?

      rows << Row.new(number:, jan:, isrc:, titles: row['original_songs'].to_s.strip, codes: row['original_song_codes'].to_s.strip)
    end
    rows
  end

  def validate_headers!(headers)
    raise InvalidInput, 'TSVのヘッダーが不正です。' if headers.blank? || headers.any?(&:blank?) || headers.uniq.size != headers.size
    return if headers.include?('isrc') && headers.intersect?(%w[jan jan_code]) && headers.intersect?(%w[original_songs original_song_codes])

    raise InvalidInput, 'TSVにはjanまたはjan_code、isrc、original_songsまたはoriginal_song_codesが必要です。'
  end

  def build_assignments(rows, songs_by_code, titles, tracks)
    assignments = {}
    rows.each do |row|
      track = tracks[[row.jan, row.isrc]]
      fail_row!(row.number, "楽曲が見つかりません (#{row.jan} / #{row.isrc})") unless track

      codes = resolve_codes(row, songs_by_code, titles)
      next if codes.nil?

      before_codes = track.original_songs.map(&:code).sort
      previous = assignments[track.id]
      fail_row!(row.number, "同じ楽曲の原曲指定が#{previous.row.number}行目と一致しません。") if previous && previous.after_codes != codes

      assignments[track.id] = Assignment.new(row:, track_id: track.id, before_codes:, after_codes: codes)
    end
    assignments.values
  end

  def resolve_codes(row, songs_by_code, titles)
    if row.codes.present?
      codes = JSON.parse(row.codes)
      fail_row!(row.number, 'original_song_codesは文字列のJSON配列で指定してください。') unless codes.is_a?(Array) && codes.all? { |code| code.is_a?(String) && code.present? }

      missing = codes.reject { |code| songs_by_code.key?(code) }
      fail_row!(row.number, "原曲コードが見つかりません (#{missing.join(', ')})") if missing.any?
      codes.uniq.sort
    elsif row.titles.present?
      resolve_titles(row, titles)
    end
  rescue JSON::ParserError
    fail_row!(row.number, 'original_song_codesは文字列のJSON配列で指定してください。')
  end

  def title_parts(title)
    title.split('/', -1).map { |part| part.gsub(/\A[[:space:]]+|[[:space:]]+\z/, '') }
  end

  def resolve_titles(row, titles)
    # タイトル自体にも / が入り得る。全体を一意に分解できる組み合わせだけを採用する。
    parts = title_parts(row.titles)
    paths = { parts.size => [nil] }
    (parts.size - 1).downto(0) do |index|
      choices = []
      titles.fetch(parts[index], []).each do |song_parts, code|
        next unless parts[index, song_parts.size] == song_parts

        paths.fetch(index + song_parts.size, []).each { |rest| choices << [code, rest] }
        break if choices.size >= 2
      end
      paths[index] = choices.first(2)
    end

    matches = paths.fetch(0, [])
    fail_row!(row.number, "解決できない原曲名があります (#{row.titles})") if matches.empty?
    fail_row!(row.number, "原曲名が曖昧です。コードで指定してください (#{row.titles})") unless matches.one?
    codes = []
    match = matches.first
    while match
      code, match = match
      codes << code
    end
    codes.uniq.sort
  end

  def apply_assignments(assignments, changes, songs_by_code)
    Track.transaction(requires_new: true) do
      tracks = assignments.map(&:track_id).sort.each_slice(1000).flat_map do |ids|
        Track.where(id: ids).order(:id).lock.preload(:original_songs).to_a
      end.index_by(&:id)
      assignments.each do |assignment|
        track = tracks[assignment.track_id]
        next if track && [track.jan_code, track.isrc] == [assignment.row.jan, assignment.row.isrc] && track.original_songs.map(&:code).sort == assignment.before_codes

        fail_row!(assignment.row.number, '検証後に楽曲または原曲の紐付けが変更されました。再実行してください。')
      end

      codes = assignments.flat_map(&:after_codes).uniq
      current_songs = OriginalSong.where(code: codes).order(:code).lock.index_by(&:code)
      raise InvalidInput, '検証後に原曲情報が変更されました。再実行してください。' if codes.any? { |code| current_songs[code]&.attributes != songs_by_code.fetch(code).attributes }

      changes.each.with_index(1) do |assignment, index|
        tracks.fetch(assignment.track_id).original_songs = current_songs.values_at(*assignment.after_codes)
        yield index, changes.size if index == changes.size || (index % 100).zero?
      end
      changes.size
    end
  end

  def fail_row!(number, message)
    raise InvalidInput, "TSV #{number}行目: #{message}"
  end
end
