# frozen_string_literal: true

require 'test_helper'

class StreamingCatalogTest < ActiveSupport::TestCase
  include AdminCatalogFactory

  test '一括取得後も採用版と曲の更新が同じインスタンスの名前と画像に反映される' do
    album = create_catalog_album('9794500000040', services: %i[spotify line_music ytmusic], name: 'Current')
    album.spotify_album.update!(payload: { 'images' => [{ 'url' => 'old' }] })
    album.line_music_album.update!(name: 'ライン', payload: { 'image_url' => 'line' })
    album.update!(title_source_override: 'line_music')
    track = album.tracks.sole
    Album.preload_display_titles([album])

    assert_equal 'ライン', track.album_name
    assert_equal 'line', track.image_url
    LineMusicAlbum.find(album.line_music_album.id).update!(name: '更新', payload: { 'image_url' => 'new' })
    LineMusicTrack.find_by!(track:).update!(name: '曲名')

    assert_equal '更新', album.display_name
    assert_equal '曲名', track.name
    assert_equal 'new', track.image_url
    album.update!(title_source_override: 'ytmusic')
    album.ytmusic_tracks.sole.update!(name: '動画')

    assert_equal '動画', track.name
  end

  test 'only the selected Apple Music edition supplies titles, images, positions and Algolia tracks' do
    album = create_catalog_album('9794500000010', tracks: 2, services: [:apple_music], name: 'Current')
    album.update!(is_touhou: true, title_source_override: 'apple_music')
    first, second = album.tracks.order(:isrc).to_a
    album.apple_music_album.update!(payload: artwork('current'))
    create_service_album(:apple_music, album, [second, first], name: '未採用盤', apple_music_id: 'other', payload: artwork('other'))
    album.apple_music_album.apple_music_tracks.find_by!(track: first).update!(track_number: 3)

    assert_equal 'Current 1', first.name
    assert_equal 'current', first.image_url
    assert_equal [second, first], album.tracks.in_album_order.to_a
    assert_equal 'Current', album.display_name
    assert_equal 'Current 1', AlbumTitleResolver.for_many([album]).fetch(album.id).display_track_name(first)
    assert_empty Admin::CatalogSearch.albums(Album.all, '%未採用盤%')
    assert_empty Admin::CatalogSearch.tracks(Track.all, '%未採用盤%')
    assert_equal ['Current 2', 'Current 1'], AppleMusicAlbumsToAlgoliaPresenter.new([album]).as_json.sole.fetch(:tracks).pluck(:name)

    album.apple_music_album.update!(selection_status: 'candidate')
    album.reload

    assert_equal album.jan_code, album.display_name
    assert_predicate album.display_title_resolution, :invalid_override?
    assert_nil first.apple_music_track(album)
    assert_equal [first, second], album.tracks.missing_apple_music_tracks.order(:isrc).to_a
    assert_empty LineMusicTrack.source_track_sets_for(album)
    assert_empty AppleMusicAlbumsToAlgoliaPresenter.new([album]).as_json
  end

  test 'rejected YouTube Music data never changes dates, availability, Algolia or snapshot output' do
    album = create_catalog_album('9794500000020', tracks: 2, services: [], name: 'Current')
    album.update!(is_touhou: true)
    first, second = album.tracks.order(:isrc).to_a
    date = Date.new(2026, 1, 12)
    selected = create_service_album(:ytmusic, album, [first], name: 'Current', distributed_on: date)
    create_service_album(:ytmusic, album, [first, second], name: 'Rejected', browse_id: 'wrong', distributed_on: date - 90, selection_status: 'rejected')

    assert_equal date, Admin::AlbumCatalog.new([album]).distributed_on(album)
    assert_equal({ date => 1 }, Admin::AlbumReleases.new(Album.unscoped, selected: nil).counts)
    assert_equal [[date, 1]], Admin::ReleaseForecast.new(today: date).recent_days
    assert_nil second.ytmusic_track(album)
    assert_equal [second], album.tracks.missing_ytmusic_tracks.to_a
    assert_equal ['Current 1'], YtmusicAlbumsToAlgoliaPresenter.new([album]).as_json.sole.fetch(:tracks).pluck(:name)

    snapshot = CatalogSnapshot::Builder.new.build

    assert_equal [selected], snapshot.service_albums.fetch(:ytmusic)
    assert_equal ['Current 1'], snapshot.service_tracks.fetch(:ytmusic).map(&:name)
  end

  test 'Spotify quarantines a mismatching payload and holds genuinely ambiguous matches' do
    album = create_catalog_album('9794500000030', services: [:spotify], name: 'Current')
    album.update!(is_touhou: true)
    track = album.tracks.sole
    current = album.spotify_tracks.sole
    other = current.dup
    other.update!(spotify_id: 'other', name: 'Wrong', payload: { 'album' => { 'id' => 'another-album' } })

    assert_equal current, track.spotify_track(album)
    assert_equal 'Current 1', track.display_name
    assert_equal [current], LineMusicTrack.source_track_sets_for(album).sole.fetch(:tracks)
    assert_equal [current], CatalogSnapshot::Builder.new.build.service_tracks.fetch(:spotify)
    assert_equal ['Current 1'], SpotifyAlbumsToAlgoliaPresenter.new([album.reload]).as_json.sole.fetch(:tracks).pluck(:name)

    other.update!(payload: { 'album' => { 'id' => album.spotify_album.spotify_id } })

    assert_nil track.reload.spotify_track(album)
    assert_equal [track], album.tracks.missing_spotify_tracks.to_a
    assert_equal track.isrc, AlbumTitleResolver.for(album).display_track_name(track)
    assert_empty SpotifyAlbumsToAlgoliaPresenter.new([album.reload]).as_json.sole.fetch(:tracks)

    report = CatalogSnapshot::QualityGate.new(CatalogSnapshot::Builder.new.build).call

    assert_includes report.errors.pluck(:code), 'ambiguous_service_track'
  end

  private

  def artwork(url)
    { 'attributes' => { 'artwork' => { 'url' => url } } }
  end
end
