# frozen_string_literal: true

require 'test_helper'

class AppleMusicTrackTest < ActiveSupport::TestCase
  AppleMusicApiTrack = Struct.new(
    :id,
    :isrc,
    :name,
    :artist_name,
    :composer_name,
    :url,
    :release_date,
    :disc_number,
    :track_number,
    :duration_in_millis,
    keyword_init: true
  ) do
    def as_json(*)
      { 'id' => id, 'name' => name, 'attributes' => { 'isrc' => isrc } }
    end
  end

  # 同じトラックでも Apple Music 側で括弧が全角/半角に揺れることがあり、
  # 以前は表記が変わるたびに新しい行が作られていた。
  test 'save_track reuses the row when only the title notation changes' do
    apple_music_album = create_apple_music_album
    apple_music_id = "am-track-#{SecureRandom.hex(4)}"
    isrc = "ISRC#{SecureRandom.hex(4)}"

    assert_difference -> { AppleMusicTrack.unscoped.count }, 1 do
      AppleMusicTrack.save_track(
        apple_music_album,
        build_api_track(id: apple_music_id, isrc:, name: 'silently arity（SA ver.）')
      )
    end

    assert_no_difference -> { AppleMusicTrack.unscoped.count } do
      @apple_music_track = AppleMusicTrack.save_track(
        apple_music_album,
        build_api_track(id: apple_music_id, isrc:, name: 'silently arity(SA ver.)', duration_in_millis: 254_000)
      )
    end

    assert_equal 'silently arity(SA ver.)', @apple_music_track.reload.name
    assert_equal 254_000, @apple_music_track.duration_ms
  end

  test 'save_track creates separate rows for different Apple Music tracks in the same album' do
    apple_music_album = create_apple_music_album

    assert_difference -> { AppleMusicTrack.unscoped.count }, 2 do
      AppleMusicTrack.save_track(
        apple_music_album,
        build_api_track(id: "am-track-#{SecureRandom.hex(4)}", isrc: "ISRC#{SecureRandom.hex(4)}", track_number: 1)
      )
      AppleMusicTrack.save_track(
        apple_music_album,
        build_api_track(id: "am-track-#{SecureRandom.hex(4)}", isrc: "ISRC#{SecureRandom.hex(4)}", track_number: 2)
      )
    end
  end

  test '未取得の楽曲を問い合わせる前に処理済み件数とISRCを通知する' do
    album = Album.create!(jan_code: "apple-progress-#{SecureRandom.hex(4)}")
    2.times { Track.create!(album:, isrc: "ISRC#{SecureRandom.hex(4)}") }
    fetched = []
    updates = []
    client = Class.new
    client.define_singleton_method(:fetch_tracks_by_isrc) { |isrc| fetched << isrc }

    stub_const(AppleMusicClient, :Track, client) do
      AppleMusicTrack.fetch_tracks_and_albums(progress_callback: ->(**attrs) { updates << attrs })
    end

    assert_equal [[0, 2], [1, 2]], updates.pluck(:current, :total)
    fetched.zip(updates).each { |isrc, update| assert_includes update[:message], isrc }
  end

  test '件数が同じでも未取得項目を補完し、完全な版は再取得しない' do
    album = create_apple_music_album
    album.update!(total_tracks: 1)
    song = build_api_track(id: 'one', isrc: 'recording')
    row = AppleMusicTrack.save_track(album, song)
    row.update!(url: '')
    requests = []
    client = Class.new
    client.define_singleton_method(:get_relationship) do |id, *|
      requests << id
      [song]
    end

    stub_const(AppleMusic, :Album, client) do
      assert_no_difference 'AppleMusicTrack.count' do
        2.times { AppleMusicClient::Track.fetch_album_tracks(album) }
      end
    end
    assert_equal [album.apple_music_id], requests
    assert_equal song.url, row.reload.url
  end

  test 'ISRCから既存作品の不足曲を補い、完全な曲目は再取得しない' do
    album = create_apple_music_album
    album.update!(total_tracks: 1, payload: { 'relationships' => { 'tracks' => { 'data' => [{ 'id' => 'one' }] } } })
    song = build_api_track(id: 'one', isrc: 'recording')
    song.define_singleton_method(:albums) { { 'data' => [{ 'id' => album.apple_music_id }] } }
    songs = Class.new
    songs.define_singleton_method(:get_collection_by_isrc) { |_| [song] }
    requests = []
    albums = Class.new
    albums.define_singleton_method(:get_relationship) do |id, *|
      requests << id
      [song]
    end
    stub_const(AppleMusic, :Song, songs) do
      stub_const(AppleMusic, :Album, albums) do
        2.times { AppleMusicClient::Track.fetch_tracks_by_isrc(song.isrc) }
      end
    end

    assert_equal [album.apple_music_id], requests
    assert_equal song.id, album.apple_music_tracks.sole.apple_music_id
  end

  private

  def create_apple_music_album
    album = Album.create!(jan_code: "apple-music-track-#{SecureRandom.hex(4)}")

    AppleMusicAlbum.create!(
      album:,
      apple_music_id: "am-album-#{SecureRandom.hex(4)}",
      name: 'Apple Music Album',
      label: ::Album::TOUHOU_MUSIC_LABEL,
      payload: {}
    )
  end

  def build_api_track(**attributes)
    AppleMusicApiTrack.new(
      name: 'Apple Music Track',
      artist_name: '幽閉サテライト',
      composer_name: 'HiZuMi',
      url: 'https://music.apple.com/jp/song/test',
      release_date: Date.new(2026, 1, 1),
      disc_number: 1,
      track_number: 1,
      duration_in_millis: 240_000,
      **attributes
    )
  end
end
