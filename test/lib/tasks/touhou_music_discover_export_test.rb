# frozen_string_literal: true

require 'test_helper'
require 'rake'
require 'tmpdir'

class TouhouMusicDiscoverExportTest < ActiveSupport::TestCase
  include AdminCatalogFactory

  Rake::Task.define_task(:environment)
  load Rails.root.join('lib/tasks/touhou_music_discover.rake')
  load Rails.root.join('lib/tasks/streaming.rake')

  setup do
    Rake::Task['touhou_music_discover:export:for_algolia'].reenable
  end

  test 'CLIと管理画面で原曲未確定を保留し混在する曲を同じ基準で判定する' do
    empty = Album.create!(jan_code: 'empty')
    album = create_catalog_album('mixed', tracks: 3, services: [])
    original, mixed, unknown = album.tracks.order(:isrc).to_a
    original.original_songs << create_admin_original_song('original', title: 'オリジナル')
    mixed.original_songs << [create_admin_original_song('other', title: 'その他'), create_admin_original_song('song')]
    mixed.update!(is_touhou: false)
    album.update!(is_touhou: false)
    task = Rake::Task['touhou_music_discover:change_is_touhou_flag']
    state = -> { [empty, album, original, mixed, unknown].map { it.reload.is_touhou } }
    before = state.call
    output, = capture_io { with_env('DRY_RUN' => '1') { task.execute } }

    assert_includes output, '変更予定: 2件'
    assert_equal before, state.call
    capture_io { with_env('DRY_RUN' => '0') { task.execute } }

    assert_equal [true, false, false, true, true], state.call
    original.update!(is_touhou: true)
    mixed.update!(is_touhou: false)
    Admin::Actions::ChangeTouhouFlag.new.handle({})

    assert_equal [true, false, false, true, true], state.call
  end

  test 'サークル設定はLINE MUSICだけでもプレビューと本適用が一致する' do
    album = create_catalog_album('line-only', services: [:line_music])
    circle = Circle.create!(name: '配信サークル')
    album.line_music_album.update!(payload: { 'artists' => [{ 'artist_name' => circle.name }] })
    task = Rake::Task['touhou_music_discover:associate_album_with_circle']
    output, = capture_io { with_env('DRY_RUN' => '1') { task.execute } }

    assert_includes output, '設定予定: 1件'
    assert_empty album.reload.circles
    capture_io { with_env('DRY_RUN' => '0') { task.execute } }

    assert_equal [circle], album.reload.circles.to_a
  end

  test 'spotify export outputs active spotify albums only' do
    active_album = Album.create!(jan_code: "export-active-spotify-#{SecureRandom.hex(4)}", is_touhou: true)
    inactive_album = Album.create!(jan_code: "export-inactive-spotify-#{SecureRandom.hex(4)}", is_touhou: true)
    active_spotify_album = create_spotify_album(album: active_album, spotify_id: 'export-active-spotify-album', name: 'Export Active Spotify Album', active: true)
    inactive_spotify_album = create_spotify_album(album: inactive_album, spotify_id: 'export-inactive-spotify-album', name: 'Export Inactive Spotify Album', active: false)
    active_track = Track.create!(album: active_album, isrc: "JPABC#{SecureRandom.alphanumeric(7).upcase}")
    inactive_track = Track.create!(album: inactive_album, isrc: "JPABC#{SecureRandom.alphanumeric(7).upcase}")
    create_spotify_track(album: active_album, track: active_track, spotify_album: active_spotify_album, spotify_id: 'export-active-spotify-track', name: 'Export Active Spotify Track')
    create_spotify_track(album: inactive_album, track: inactive_track, spotify_album: inactive_spotify_album, spotify_id: 'export-inactive-spotify-track', name: 'Export Inactive Spotify Track')

    output = export_tsv('spotify', 'spotify_touhou_music')

    assert_includes output, 'Export Active Spotify Album'
    assert_includes output, 'Export Active Spotify Track'
    assert_not_includes output, 'Export Inactive Spotify Album'
    assert_not_includes output, 'Export Inactive Spotify Track'
  end

  test 'touhou music with original songs export preloads original songs' do
    original = Original.create!(
      code: "export-original-#{SecureRandom.hex(4)}",
      title: 'Export Original',
      short_title: 'Export Original',
      original_type: 'windows',
      series_order: 1.0
    )
    original_songs = Array.new(2) do |index|
      OriginalSong.create!(
        code: "export-original-song-#{SecureRandom.hex(4)}",
        original:,
        title: "Export Original Song #{index + 1}",
        track_number: index + 1
      )
    end
    album = Album.create!(jan_code: "export-original-songs-#{SecureRandom.hex(4)}", is_touhou: true)
    tracks = Array.new(2) do |index|
      Track.create!(album:, isrc: "JPDEF#{SecureRandom.alphanumeric(7).upcase}").tap do |track|
        track.original_songs << original_songs[index]
      end
    end

    output = nil
    original_song_queries = count_original_song_selects do
      output = export_tsv('touhou_music_with_original_songs')
    end

    tracks.each { |track| assert_includes output, track.isrc }
    original_songs.each { |original_song| assert_includes output, original_song.title }
    assert_operator original_song_queries, :<=, 1
  end

  test '原曲TSVの入出力で先頭ゼロのJANと同名原曲のコードと引用を保持する' do
    original = Original.create!(code: 'roundtrip-source', title: '作品', short_title: '作品', original_type: 'windows', series_order: 1)
    title = "曲名/別名\t\"引用\"\n続き"
    song = OriginalSong.create!(code: '001001', original:, title:, track_number: 1)
    OriginalSong.create!(code: '001002', original:, title:, track_number: 2)
    album = Album.create!(jan_code: '0123456789012')
    track = Track.create!(album:, isrc: 'JPABC1234567')
    track.original_songs << song

    Dir.mktmpdir do |directory|
      Dir.chdir(directory) do
        Rake::Task['touhou_music_discover:export:touhou_music_with_original_songs'].execute
        row = CSV.read('tmp/export/touhou_music_with_original_songs.tsv', col_sep: "\t", headers: true).first

        assert_equal album.jan_code, row['jan']
        assert_equal title, row['original_songs']
        assert_equal [song.code], JSON.parse(row['original_song_codes'])
        track.original_songs = []
        Rake::Task['touhou_music_discover:import:touhou_music_with_original_songs'].execute

        assert_equal [song], track.reload.original_songs
      end
    end
  end

  test 'slim export uses one normalized title source for the album' do
    album = Album.create!(jan_code: "export-slim-#{SecureRandom.hex(4)}", is_touhou: true)
    track = Track.create!(album:, isrc: "JPGHI#{SecureRandom.alphanumeric(7).upcase}")
    spotify_album = create_spotify_album(album:,
                                         spotify_id: 'export-slim-spotify-album',
                                         name: 'English Collection',
                                         active: true)
    apple_album = AppleMusicAlbum.create!(
      album:,
      apple_music_id: 'export-slim-apple-album',
      name: '日本語コレクション',
      label: Album::TOUHOU_MUSIC_LABEL,
      total_tracks: 1,
      payload: {}
    )
    create_spotify_track(album:, track:, spotify_album:, spotify_id: 'export-slim-spotify-track', name: 'English Track')
    AppleMusicTrack.create!(
      album:,
      track:,
      apple_music_album: apple_album,
      apple_music_id: 'export-slim-apple-track',
      artist_name: '',
      composer_name: '',
      name: '日本語曲',
      label: Album::TOUHOU_MUSIC_LABEL,
      disc_number: 1,
      track_number: 1,
      payload: {}
    )

    output = export_tsv('touhou_music_slim')

    assert_includes output, "日本語コレクション\t1\t日本語曲"
    assert_not_includes output, 'English Collection'
    assert_not_includes output, 'English Track'
  end

  test 'album and track exports agree on editions and prefer the active Spotify album in the payload' do
    album = Album.create!(jan_code: 'export-editions')
    track = Track.create!(album:, isrc: 'JPABC1234567')
    spotify_album = create_spotify_album(album:, spotify_id: 'active', name: 'Active', active: true)
    spotify_album.update!(payload: { 'artists' => [] }, url: 'spotify/active')
    %w[other active].each do |source|
      record = create_spotify_track(album:, track:, spotify_album:, spotify_id: source, name: source)
      record.update!(payload: { 'album' => { 'id' => source } }, url: "spotify/track/#{source}")
    end

    %w[new old].each_with_index do |version, index|
      created_at = (2 - index).days.ago
      apple = AppleMusicAlbum.create!(album:, apple_music_id: version, name: version, label: Album::TOUHOU_MUSIC_LABEL,
                                      url: "apple/#{version}", created_at:)
      AppleMusicTrack.create!(album:, track:, apple_music_album: apple, apple_music_id: version, name: version,
                              label: Album::TOUHOU_MUSIC_LABEL, url: "apple/track/#{version}", disc_number: 1, track_number: index + 1)
      youtube = YtmusicAlbum.create!(album:, browse_id: version, name: version, url: "youtube/#{version}", created_at:)
      YtmusicTrack.create!(album:, track:, ytmusic_album: youtube, video_id: version, playlist_id: version,
                           name: version, url: "youtube/track/#{version}", track_number: index + 1)
    end
    AppleMusicAlbum.create!(album:, apple_music_id: 'empty', name: 'empty', label: Album::TOUHOU_MUSIC_LABEL, url: 'apple/empty')

    albums, full, slim = with_env('REVIEW' => '1') do
      MusicExport::FILES.map { |name| CSV.parse(export_tsv(name), col_sep: "\t", headers: true) }
    end
    track_columns = %w[no spotify_track_url apple_music_track_url youtube_music_track_url]

    assert_equal [album.jan_code], albums['jan']
    assert_equal [track.isrc], full['isrc']
    assert_equal 1, slim.size
    assert_equal %w[spotify/active apple/new youtube/new], albums.first.values_at('spotify_album_url', 'apple_music_album_url', 'ytmusic_album_url')
    assert_equal %w[spotify/active apple/new youtube/new], full.first.values_at('spotify_album_url', 'apple_music_album_url', 'youtube_music_album_url')
    assert_equal %w[1 spotify/track/active apple/track/new youtube/track/new], full.first.values_at(*track_columns)
    assert_equal full.first.values_at(*track_columns), slim.first.values_at(*track_columns)
  end

  test '同じ版に同じ録音が複数ある場合は順序によらず保留する' do
    album = Album.create!(jan_code: 'export-stable-order')
    active = create_spotify_album(album:, spotify_id: 'current', name: 'Current', active: true)
    inactive = create_spotify_album(album:, spotify_id: 'inactive', name: 'Inactive', active: false)
    %w[JPABC1234568 JPABC1234567].each do |isrc|
      track = Track.create!(album:, isrc:)
      old = create_spotify_track(album:, track:, spotify_album: inactive, spotify_id: "old-#{isrc}", name: 'Old')
      old.update!(url: "old/#{isrc}", payload: { 'album' => { 'id' => active.spotify_id } })
      2.times do |version|
        record = create_spotify_track(album:, track:, spotify_album: active, spotify_id: "#{version}-#{isrc}", name: version)
        record.update!(url: "spotify/#{version}/#{isrc}")
      end
    end

    entry = MusicExport.albums.sole
    expected = entry.tracks.map { |row| [row.track.isrc, row.spotify] }

    assert_equal %w[JPABC1234567 JPABC1234568], expected.map(&:first)
    assert(expected.all? { |_, record| record.nil? })

    entry.album.tracks.each { |track| track.spotify_tracks.target.reverse! }
    actual = entry.tracks.map { |row| [row.track.isrc, row.spotify] }

    assert_equal expected, actual
  end

  test '採用版の6動画だけを出力し、採用解除後は確認用の出力に限りリンクを外す' do
    album = Album.create!(jan_code: '4582736137299')
    good = %w[6Qj4rkdmr74 lmxy9a5uJrk p2_0Zpa5oEQ GMjLnhCRJ9A ErRu2Ta4rts pckcxtKIlTs]
    wrong = %w[qf9uki9leQk N1m9COWsu1g DzNcrmiDuno kWuADdyxti4 r1Ebsia50Ck hkFZ10290rc]
    tracks = Array.new(6) { |i| Track.create!(album:, isrc: "JPABC000000#{i}") }
    { 'MPREb_GUOw9D0oUqP' => good, 'MPREb_YliLHshW0qS' => wrong }.each do |id, videos|
      edition = YtmusicAlbum.create!(album:, browse_id: id, name: 'Inferno', url: id)
      videos.each_with_index do |video, index|
        YtmusicTrack.create!(album:, track: tracks[index], ytmusic_album: edition, video_id: video, url: video,
                             playlist_id: id, name: index.zero? ? 'Inferno' : video, track_number: index + 1)
      end
    end
    task = Rake::Task['streaming:export']
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        task.execute
        paths = MusicExport::FILES.map { MusicExport::DIRECTORY.join("#{it}.tsv") }
        originals = paths.map(&:read)

        assert_includes originals.first, 'MPREb_GUOw9D0oUqP'
        assert_not_includes originals.join, 'MPREb_YliLHshW0qS'
        originals.drop(1).each { |text| assert_equal good, CSV.parse(text, headers: true, col_sep: "\t")['youtube_music_track_url'] }
        wrong.each { |id| assert_not_includes originals.join, id }
        album.reload.ytmusic_album.update!(selection_status: 'candidate')

        with_env('REVIEW' => '0') { assert_raises(MusicExport::Conflict) { task.execute } }
        assert_equal originals, paths.map(&:read)
        with_env('REVIEW' => '1') { task.execute }

        assert_equal [nil] * 6, CSV.parse(paths.last.read, headers: true, col_sep: "\t")['youtube_music_track_url']
        assert_equal [[album.jan_code, 'ytmusic']], JSON.parse(MusicExport::DIRECTORY.join('streaming_audit.json').read)['holds']
        StreamingCorrections.write([album.jan_code], MusicExport::DIRECTORY)

        assert_equal ['unlink'], CSV.read(MusicExport::DIRECTORY.join('link_changes.tsv'), headers: true, col_sep: "\t")['action'].uniq
      end
    end
  end

  test 'Algolia export includes selected albums even when their tracks are stale' do
    album = Album.create!(jan_code: "export-algolia-stale-#{SecureRandom.hex(4)}", is_touhou: true)
    track = Track.create!(album:, isrc: "JPKLM#{SecureRandom.alphanumeric(7).upcase}")
    spotify_album = create_spotify_album(
      album:,
      spotify_id: 'export-algolia-stale-spotify-album',
      name: 'Export Algolia Stale Album',
      active: true
    )
    spotify_track = create_spotify_track(
      album:,
      track:,
      spotify_album:,
      spotify_id: 'export-algolia-stale-spotify-track',
      name: 'Export Algolia Stale Spotify Track'
    )
    apple_music_album = AppleMusicAlbum.create!(
      album:,
      apple_music_id: 'export-algolia-stale-apple-album',
      name: 'Export Algolia Stale Album',
      label: Album::TOUHOU_MUSIC_LABEL,
      total_tracks: 1,
      payload: { 'attributes' => {} }
    )
    apple_music_track = AppleMusicTrack.create!(
      album:,
      track:,
      apple_music_album:,
      apple_music_id: 'export-algolia-stale-apple-track',
      name: 'Export Algolia Stale Apple Track',
      label: Album::TOUHOU_MUSIC_LABEL,
      url: 'https://music.apple.com/jp/song/export-algolia-stale',
      disc_number: 1,
      track_number: 1,
      payload: {}
    )
    line_music_album = LineMusicAlbum.create!(
      album:,
      line_music_id: 'export-algolia-stale-line-album',
      name: 'Export Algolia Stale Album',
      total_tracks: 1,
      payload: { 'artists' => [] }
    )
    line_music_track = LineMusicTrack.create!(
      album:,
      track:,
      line_music_album:,
      line_music_id: 'export-algolia-stale-line-track',
      name: 'Export Algolia Stale LINE Track',
      url: 'https://music.line.me/webapp/track/export-algolia-stale',
      disc_number: 1,
      track_number: 1,
      payload: {}
    )

    stale_at = 2.months.ago
    [spotify_track, apple_music_track, line_music_track].each do |service_track|
      service_track.assign_attributes(updated_at: stale_at)
      service_track.save!(touch: false)
    end

    Dir.mktmpdir('algolia-export-test') do |directory|
      with_env('JAN_CODES' => album.jan_code, 'ALGOLIA_OUTPUT_DIR' => directory) do
        capture_io { Rake::Task['touhou_music_discover:export:for_algolia'].invoke }
      end

      {
        'touhou_music_spotify_for_algolia.json' => 'Export Algolia Stale Spotify Track',
        'touhou_music_apple_music_for_algolia.json' => 'Export Algolia Stale Apple Track',
        'touhou_music_line_music_for_algolia.json' => 'Export Algolia Stale LINE Track'
      }.each do |filename, track_name|
        rows = JSON.parse(File.read(File.join(directory, filename)))
        object_ids = rows.map { |row| row.fetch('objectID') }
        track_names = rows.first.fetch('tracks').map { |row| row.fetch('name') }

        assert_equal [album.id], object_ids
        assert_equal [track_name], track_names
      end
    end
  end

  test 'Algolia export rejects unknown JAN codes before writing files' do
    Dir.mktmpdir('algolia-export-invalid-test') do |directory|
      error = with_env('JAN_CODES' => 'missing-jAN-code', 'ALGOLIA_OUTPUT_DIR' => directory) do
        assert_raises(ArgumentError) do
          Rake::Task['touhou_music_discover:export:for_algolia'].invoke
        end
      end

      assert_empty Dir.children(directory)
      assert_match 'missing-jAN-code', error.message
    end
  end

  test 'Algolia full export includes albums whose tracks are stale' do
    album = Album.create!(jan_code: "export-algolia-full-#{SecureRandom.hex(4)}", is_touhou: true)
    track = Track.create!(album:, isrc: "JPMNO#{SecureRandom.alphanumeric(7).upcase}")
    spotify_album = create_spotify_album(
      album:,
      spotify_id: 'export-algolia-full-spotify-album',
      name: 'Export Algolia Full Album',
      active: true
    )
    spotify_track = create_spotify_track(
      album:,
      track:,
      spotify_album:,
      spotify_id: 'export-algolia-full-spotify-track',
      name: 'Export Algolia Full Track'
    )
    spotify_track.assign_attributes(updated_at: 2.months.ago)
    spotify_track.save!(touch: false)

    Dir.mktmpdir('algolia-full-export-test') do |directory|
      with_env('FULL_EXPORT' => '1', 'ALGOLIA_OUTPUT_DIR' => directory) do
        capture_io { Rake::Task['touhou_music_discover:export:for_algolia'].invoke }
      end

      rows = JSON.parse(File.read(File.join(directory, 'touhou_music_spotify_for_algolia.json')))
      object_ids = rows.map { |row| row.fetch('objectID') }

      assert_includes object_ids, album.id
    end
  end

  private

  def count_original_song_selects(&)
    count = 0
    subscriber = lambda do |_name, _started, _finished, _unique_id, payload|
      sql = payload[:sql]
      count += 1 if sql.start_with?('SELECT') && sql.include?('FROM "original_songs"')
    end

    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record', &)
    count
  end

  def create_spotify_album(album:, spotify_id:, name:, active:)
    SpotifyAlbum.create!(
      album:,
      spotify_id:,
      album_type: 'album',
      name:,
      label: Album::TOUHOU_MUSIC_LABEL,
      release_date: Date.new(2026, 5, 6),
      total_tracks: 1,
      active:,
      payload: { 'available_markets' => ['JP'] }
    )
  end

  def create_spotify_track(album:, track:, spotify_album:, spotify_id:, name:)
    SpotifyTrack.create!(
      album:,
      track:,
      spotify_album:,
      spotify_id:,
      name:,
      label: Album::TOUHOU_MUSIC_LABEL,
      disc_number: 1,
      track_number: 1,
      duration_ms: 180_000,
      payload: {}
    )
  end

  # 開発用の出力と他の並列ワーカーの出力を上書きしないよう、相対パスの起点を分ける。
  def export_tsv(name, filename = name)
    task = Rake::Task["touhou_music_discover:export:#{name}"]
    task.reenable
    Dir.mktmpdir do |directory|
      Dir.chdir(directory) do
        task.invoke
        File.read("tmp/export/#{filename}.tsv")
      end
    end
  end

  def with_env(overrides)
    previous = overrides.keys.index_with { |key| ENV.fetch(key, nil) }
    overrides.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| ENV[key] = value }
  end
end
