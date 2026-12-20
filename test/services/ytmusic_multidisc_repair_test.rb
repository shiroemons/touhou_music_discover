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

  test '盤内採番と通し採番を同じ順に並べ、通常取得では既存の誤対応を上書きしない' do
    @spotify.each_with_index { |row, index| row.update!(track_number: index + 1) }

    assert_equal @rows.map(&:track_id).zip(@items).to_h, matched
    YtmusicTrack.process_album(@album.reload)

    assert_equal 'video1', @rows.second.reload.video_id

    @rows.last.destroy!
    YtmusicTrack.process_album(@album.reload)

    assert_equal 'video3', @edition.ytmusic_tracks.find_by!(track_id: @apple.last.track_id).video_id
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
