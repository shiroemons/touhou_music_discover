# frozen_string_literal: true

require 'test_helper'

class YtmusicMultidiscRepairTest < ActiveSupport::TestCase
  include AdminCatalogFactory

  class Collector < DistributionDate::YtmusicCollector
    attr_accessor :on_fetch, :wrong_id

    private

    def fetch_video(video_id)
      on_fetch&.call
      YtMusic::Video.new(
        'videoDetails' => { 'videoId' => wrong_id || video_id, 'shortDescription' => 'Provided to YouTube by Label' },
        'microformat' => { 'playerMicroformatRenderer' => { 'publishDate' => '2020-12-20' } }
      )
    end
  end

  setup do
    @album = create_catalog_album('4580547313000', tracks: 3, name: '作品', services: %i[apple_music spotify ytmusic])
    @edition = @album.ytmusic_album
    @apple = @album.apple_music_tracks.to_a
    @spotify = @album.spotify_tracks.to_a
    @rows = @album.ytmusic_tracks.to_a
    @album.apple_music_album.update!(payload: { 'attributes' => { 'artistName' => 'Artist' } })
    @items = (1..3).map do |number|
      { 'track_number' => number, 'title' => "作品 #{number}", 'duration_seconds' => 180, 'video_id' => "video#{number}",
        'playlist_id' => 'list', 'url' => "https://music.youtube.com/watch?v=video#{number}&list=list" }
    end
    @edition.update!(playlist_url: 'https://music.youtube.com/playlist?list=list',
                     payload: { 'title' => '作品', 'artists' => [{ 'name' => 'Artist' }], 'tracks' => @items })
    @rows.each_with_index do |row, index|
      number = index.zero? ? 1 : index
      position = { disc_number: index.zero? ? 1 : 2, track_number: number, duration_ms: 180_500 }
      @apple[index].update!(**position, payload: { 'attributes' => { 'isrc' => row.isrc } })
      @spotify[index].update!(**position, payload: { 'external_ids' => { 'isrc' => row.isrc }, 'album' => { 'id' => @album.spotify_album.spotify_id } })
      item = @items.fetch(number - 1)
      row.assign_attributes(item.slice('track_number', 'video_id', 'playlist_id', 'url'))
      row.update!(name: item['title'], payload: item, video_metadata: { 'video_id' => item['video_id'] })
    end
    @collector = Collector.new
    @repair = YtmusicMultidiscRepair.new([@album.jan_code], collector: @collector)
  end

  test '監査は作品内の重複と盤内・通し曲番、3か所の動画IDを変更せずに出力する' do
    before = @rows.map(&:attributes)
    issue = StreamingAudit.call[:youtube_video_conflicts].find { it[:jan] == @album.jan_code }
    diff = issue[:differences].find { it[:row_id] == @rows.second.id }

    assert_equal ['video1'], issue[:duplicates]
    assert_equal [2, 1], diff.values_at(:disc, :number)
    assert_equal 'video1', diff.dig(:row, 'video_id')
    assert_equal 'video1', diff.dig(:track_payload, 'video_id')
    assert_equal 'video2', diff.dig(:album_payload, 0, 'video_id')
    assert_equal(before, @rows.map { it.reload.attributes })
    assert_raises(YtmusicVideoRepair::Conflict) { YtmusicVideoRepair.new([@album.jan_code]).preview }
  end

  test '監査で曲行・曲payload・アルバムpayload・URLそれぞれの差を識別し、一致すれば対象外' do
    @repair.apply!(@repair.preview[:token])
    audit = -> { YtmusicVideoAudit.new(@edition.reload).call }

    assert_nil audit.call
    row = @rows.last.reload
    row.update!(payload: row.payload.merge('video_id' => 'old'))

    assert_equal 'old', audit.call.dig(:differences, 0, :track_payload, 'video_id')
    row.update!(payload: @items.last, url: 'other')

    assert_includes audit.call.dig(:differences, 0, :reasons), 'url'
    row.update!(url: @items.last['url'], video_id: 'old')

    assert_equal 'old', audit.call.dig(:differences, 0, :row, 'video_id')
    row.update!(video_id: 'video3')
    @edition.payload['tracks'].last['video_id'] = 'other'
    @edition.save!

    assert_equal 'other', audit.call.dig(:differences, 0, :album_payload, 0, 'video_id')
    row.destroy!

    assert_includes audit.call[:reasons], '曲数不一致'
  end

  test '曲番と動画が一致しても内部楽曲の順序が異なる場合は通常更新を保留する' do
    @rows.zip(@items.reverse_each).each do |row, item|
      row.update!(item.slice('track_number', 'video_id', 'playlist_id', 'url'))
    end
    edition = @edition.reload
    incoming = edition.payload
    response = Struct.new(:title, :playlist_url, :track_total_count, :playable_track_count, :year).new('作品', edition.playlist_url, 3, 3, nil)
    response.define_singleton_method(:degraded?) { false }
    response.define_singleton_method(:as_json) { incoming }
    url = "https://music.youtube.com/browse/#{edition.browse_id}"

    assert_equal @rows.map(&:track_id).zip(@items).to_h, matched
    assert_not edition.update_album(response, url)
  end

  test '複数枚組の先頭盤で確認済みの別動画を汎用修復で置き換えない' do
    @repair.apply!(@repair.preview[:token])
    row = @rows.first.reload
    row.update!(video_id: 'official', url: 'https://music.youtube.com/watch?v=official&list=list')

    assert_raises(YtmusicVideoRepair::Conflict) { YtmusicVideoRepair.new([@album.jan_code]).preview }
    assert_equal 'official', row.reload.video_id
  end

  test '確認した動画だけを更新し、動画情報と配信日を再取得して原曲・楽曲を維持する' do
    @repair.apply!(@repair.preview[:token])
    row = @rows.last.reload
    original = create_admin_original_song('yt-repair')
    row.track.original_songs << original
    row.update!(video_id: 'old', playlist_id: 'old-list', url: 'old-url', video_metadata: { 'video_id' => 'old' }, provided_by: '旧提供元')
    before = row.reload.attributes
    repair = YtmusicVideoRepair.new([@album.jan_code], collector: @collector)
    plan = repair.preview

    assert_equal plan, Admin::Actions::RepairYtmusicVideos.new.handle(fields: { jans: [@album.jan_code] })
    assert_equal ['video3'], plan[:changes].pluck(:video_id)
    assert_equal before, row.reload.attributes
    assert_raises(YtmusicVideoRepair::Conflict) { repair.apply!('other') }
    @collector.wrong_id = 'unrelated'

    assert_raises(YtmusicVideoRepair::Conflict) { repair.apply!(plan[:token]) }
    assert_equal before, row.reload.attributes
    @collector.wrong_id = nil
    @collector.on_fetch = -> { @rows.first.update!(name: '変更') }

    assert_raises(YtmusicVideoRepair::Conflict) { repair.apply!(plan[:token]) }
    assert_equal before, row.reload.attributes
    @collector.on_fetch = nil
    @rows.first.update!(name: @items.first['title'])

    assert_equal 1, repair.apply!(repair.preview[:token])
    assert row.reload.matches_video?(@items.last)
    assert_equal 'video3', row.video_metadata['video_id']
    assert_equal 'Label', row.provided_by
    assert_equal plan[:changes].first.values_at(:track_id, :isrc), [row.track_id, row.isrc]
    assert_equal [original], row.track.original_songs.to_a
    assert_equal Date.new(2020, 12, 21), @edition.reload.distributed_on
    assert_empty repair.preview[:changes]
  end

  test '盤内採番と通し採番を同じ順に並べ、通常取得では既存の誤対応を上書きしない' do
    @spotify.each_with_index { |row, index| row.update!(track_number: index + 1) }

    assert_equal @rows.map(&:track_id).zip(@items).to_h, matched
    YtmusicTrack.process_album(@album.reload)

    assert_equal 'video1', @rows.second.reload.video_id

    @rows.last.destroy!
    YtmusicTrack.process_album(@album.reload)

    assert_equal 'video3', @edition.ytmusic_tracks.find_by!(track_id: @apple.last.track_id).video_id
  end

  test 'Apple Music の欠落を Spotify の完全な曲順で補い、既知の盤・曲番の矛盾は保留する' do
    @album.spotify_album.update!(payload: { 'artists' => [{ 'name' => 'Artist' }] })
    @apple.second.destroy!
    @spotify.each_with_index { |row, index| row.update!(track_number: index + 1) }
    expected = @rows.map(&:track_id).zip(@items).to_h

    assert_equal expected, matched
    @apple.last.update!(track_number: 1)

    assert_empty matched
    @apple.last.update!(track_number: 3)

    assert_equal expected, matched
    @apple.last.destroy!
    @apple.first.destroy!

    assert_equal expected, matched
    @spotify.last.update!(name: '別曲')

    assert_empty matched
  end

  test '盤の欠落・重複位置・他社との順序の矛盾・別曲を自動採用しない' do
    @spotify.last.update!(disc_number: 4)

    assert_empty matched
    @spotify.last.update!(disc_number: 2, track_number: 1)

    assert_empty matched
    @spotify.second.update!(track_number: 2)

    assert_empty matched
    @spotify.second.update!(track_number: 1)
    @spotify.last.update!(track_number: 2)
    @edition.payload['tracks'].last['title'] = '別曲'

    assert_empty matched
  end

  test '重複のない誤対応も修復し、先頭盤と楽曲IDを維持して再集計する' do
    first = @rows.first
    first.update!(video_id: 'alternate', url: 'https://music.youtube.com/watch?v=alternate&list=list')
    before = first.reload.attributes
    ids = @rows.map(&:track_id)
    plan = @repair.preview

    assert_equal %w[video2 video3], plan[:changes].pluck(:video_id)
    assert_equal 'video2', @rows.last.reload.video_id
    assert_equal 2, @repair.apply!(plan[:token])
    assert_equal before, first.reload.attributes
    assert_equal(ids, @rows.map { it.reload.track_id })
    assert_equal [1, 2, 3], @rows.map(&:track_number)
    assert_equal @items.drop(1), @rows.drop(1).map(&:payload)
    assert_equal 'video3', @rows.last.video_metadata['video_id']
    assert_equal 'Label', @rows.last.provided_by
    assert_equal Date.new(2020, 12, 21), @edition.reload.distributed_on
    assert_equal %w[video1 video2 video3], @edition.distribution_track_metadata.pluck('video_id')
    assert_empty @repair.preview[:changes]
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!(plan[:token]) }
  end

  test '曲長・ISRC・旧動画IDが合わない場合は修復対象にしない' do
    @apple.last.update!(duration_ms: 182_000)
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
    @apple.last.update!(duration_ms: 180_000, payload: {})
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
    @apple.last.update!(payload: { 'attributes' => { 'isrc' => @rows.last.isrc } })
    @rows.last.update!(video_id: 'other', url: 'https://music.youtube.com/watch?v=other&list=list')
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
  end

  test '手動訂正した配信日は再集計しない' do
    @edition.clear_distribution!(reason: '配信停止')

    assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
  end

  test '未確認の適用・別動画の応答・取得中の変更では一部だけ更新しない' do
    token = @repair.preview[:token]
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!('invalid') }
    @collector.wrong_id = 'other'
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!(token) }
    @collector.wrong_id = nil
    @collector.on_fetch = -> { @rows.last.update!(name: '取得中に変更') }
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!(token) }
    assert_equal '取得中に変更', @rows.last.reload.name
    assert_equal 'video1', @rows.second.reload.video_id
  end

  private

  def matched
    YtmusicAlbum::Match.new(@album.reload, @edition.payload).tracks
  end
end
