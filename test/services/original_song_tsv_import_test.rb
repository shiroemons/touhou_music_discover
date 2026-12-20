# frozen_string_literal: true

require 'test_helper'
require 'csv'
require 'tmpdir'

class OriginalSongTsvImportTest < ActiveSupport::TestCase
  setup do
    album = Album.create!(jan_code: '0012345678901')
    @track = Track.create!(album:, isrc: 'JPABC1234567')
    @other_track = Track.create!(album:, isrc: 'JPABC1234568')
    @original = Original.create!(code: 'original-for-tsv', title: '作品', short_title: '作品', original_type: 'windows', series_order: 1.0)
    @existing = create_song('010101', '既存曲')
    @slash = create_song('010102', 'A/B')
    @quoted = create_song('010103', "楽曲\t\"引用\"\n続き")
    @track.original_songs << @existing
    @other_track.original_songs << @existing
  end

  test '旧形式のJANを文字列として読み込み区切りを含む原曲名を一意に解決する' do
    result = import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, " A/B　/ #{@quoted.title} "]])

    assert_equal 1, result.updated_tracks
    assert_equal [@slash.code, @quoted.code], @track.reload.original_songs.map(&:code).sort
  end

  test 'コードを使うと同名や区切りを含む原曲でも往復できる' do
    duplicate = create_song('010104', @slash.title)
    result = import([%w[jan_code isrc original_songs original_song_codes],
                     [@track.jan_code, @track.isrc, @slash.title, OriginalSongTsvImport.export_codes([duplicate, @quoted])]])

    assert_equal 1, result.updated_tracks
    assert_equal [@quoted.code, duplicate.code], @track.reload.original_songs.map(&:code).sort
  end

  test '空欄は現状維持し空配列は解除する' do
    result = import([%w[jan jan_code isrc original_songs original_song_codes],
                     [@track.jan_code, @track.jan_code, @track.isrc, '', ''],
                     [@other_track.jan_code, @other_track.jan_code, @other_track.isrc, '', '[]']])

    assert_equal 1, result.updated_tracks
    assert_equal [@existing], @track.reload.original_songs
    assert_empty @other_track.reload.original_songs
  end

  test '後続行の未解決タイトルで前の行を含めて更新を中止する' do
    error = assert_raises(OriginalSongTsvImport::InvalidInput) do
      import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title],
              [@other_track.jan_code, @other_track.isrc, "#{@slash.title}/不明曲"]])
    end

    assert_match(/3行目.*不明曲/, error.message)
    assert_links_unchanged
  end

  test '同名と区切りの複数解釈を拒否する' do
    create_song('010104', 'A')
    create_song('010105', 'B')
    error = assert_raises(OriginalSongTsvImport::InvalidInput) do
      import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title]])
    end
    assert_match(/曖昧/, error.message)

    create_song('010106', @existing.title)
    assert_raises(OriginalSongTsvImport::InvalidInput) do
      import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @existing.title]])
    end
    assert_links_unchanged
  end

  test 'JANの不一致と重複行の矛盾を拒否する' do
    assert_raises(OriginalSongTsvImport::InvalidInput) do
      import([%w[jan jan_code isrc original_songs], [@track.jan_code, 'mismatch', @track.isrc, @slash.title]])
    end
    assert_raises(OriginalSongTsvImport::InvalidInput) do
      import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title],
              [@track.jan_code, @track.isrc, @quoted.title]])
    end
    assert_links_unchanged
  end

  test '必須列と列数と文字コードと不正な引用を検証する' do
    ["jan\tisrc\n", "jan\tisrc\toriginal_songs\n#{@track.jan_code}\t#{@track.isrc}\n",
     "jan\tisrc\toriginal_songs\n\xFF".b, "jan\tisrc\toriginal_songs\n#{@track.jan_code}\t#{@track.isrc}\t\""].each do |data|
      assert_raises(OriginalSongTsvImport::InvalidInput) { OriginalSongTsvImport.new(data).call }
    end
    assert_links_unchanged
  end

  test 'サイズと行数の上限を検証する' do
    stub_const(OriginalSongTsvImport, :MAX_BYTES, 32) do
      assert_raises(OriginalSongTsvImport::InvalidInput) { OriginalSongTsvImport.new(' ' * 33).call }
    end
    stub_const(OriginalSongTsvImport, :MAX_ROWS, 1) do
      assert_raises(OriginalSongTsvImport::InvalidInput) do
        import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title],
                [@other_track.jan_code, @other_track.isrc, @quoted.title]])
      end
    end
    stub_const(OriginalSongTsvImport, :MAX_FIELD_SIZE, 32) do
      assert_raises(OriginalSongTsvImport::InvalidInput) do
        import([%w[jan isrc original_songs], [@track.jan_code, @track.isrc, '長' * 33]])
      end
    end
    assert_links_unchanged
  end

  test '反映途中の例外で全件ロールバックする' do
    rows = [%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title],
            [@other_track.jan_code, @other_track.isrc, @quoted.title]]
    assert_raises(RuntimeError) do
      OriginalSongTsvImport.new(tsv(rows)).call do |current, _total|
        raise '反映処理に失敗' if current.positive?
      end
    end
    assert_links_unchanged
  end

  test '検証後に別操作で紐づけが変わったら更新を中止する' do
    rows = [%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title],
            [@other_track.jan_code, @other_track.isrc, @quoted.title]]
    error = assert_raises(OriginalSongTsvImport::InvalidInput) do
      OriginalSongTsvImport.new(tsv(rows)).call do |current, _total|
        @other_track.original_songs << @slash if current.zero?
      end
    end

    assert_match(/検証後/, error.message)
    assert_equal [@existing], @track.reload.original_songs
    assert_equal [@existing.code, @slash.code], @other_track.reload.original_songs.map(&:code).sort
  end

  test 'GitHubの404は内容が正常なTSVでも拒否する' do
    rows = [%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title]]
    stub_request(:get, OriginalSongTsvImport::GITHUB_URL).to_return(status: 404, body: tsv(rows))

    error = assert_raises(OriginalSongTsvImport::InvalidInput) { OriginalSongTsvImport.from_github(token: 'test') }

    assert_match(/404/, error.message)
    assert_links_unchanged
  end

  test 'GitHubの成功レスポンスも同じ処理で取り込む' do
    rows = [%w[jan isrc original_songs], [@track.jan_code, @track.isrc, @slash.title]]
    stub_request(:get, OriginalSongTsvImport::GITHUB_URL).to_return(status: 200, body: tsv(rows))

    result = OriginalSongTsvImport.from_github(token: 'test')

    assert_equal 1, result.updated_tracks
    assert_equal [@slash], @track.reload.original_songs
  end

  test '管理画面はMIMEによらず内容を検証する' do
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'songs.tsv')
      File.write(path, tsv([%w[jan_code isrc original_songs], [@track.jan_code, @track.isrc, @slash.title]]))
      upload = Admin::ActionUploadedFile.new(path:, content_type: 'text/plain; charset=utf-8', original_filename: 'songs.tsv')
      action = Admin::Resource.find!('tracks').action_for!('import_tracks_with_original_songs')

      assert_predicate action.run(fields: { 'tsv_file' => upload }), :success?
      assert_equal [@slash], @track.reload.original_songs
    end
  end

  private

  def create_song(code, title)
    OriginalSong.create!(code:, title:, original: @original, track_number: 1)
  end

  def tsv(rows)
    CSV.generate(col_sep: "\t") { |csv| rows.each { |row| csv << row } }
  end

  def import(rows)
    OriginalSongTsvImport.new(tsv(rows)).call
  end

  def assert_links_unchanged
    assert_equal [@existing], @track.reload.original_songs
    assert_equal [@existing], @other_track.reload.original_songs
  end
end
