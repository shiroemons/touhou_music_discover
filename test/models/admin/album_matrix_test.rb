# frozen_string_literal: true

require 'test_helper'

module Admin
  class AlbumMatrixTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    test 'builds one row per track with a cell for each service in order' do
      album = create_catalog_album('9780000000011', tracks: 2, services: %i[spotify line_music])

      matrix = build(album)

      assert_equal [1, 2], matrix.rows.map(&:number)
      assert_equal(%i[spotify apple_music ytmusic line_music], matrix.rows.first.cells.map { |cell| cell.service.key })
      assert_equal %i[delivered absent absent delivered], matrix.rows.first.cells.map(&:state)
      assert_equal 'Album 9780000000011 1', matrix.rows.first.name
    end

    test 'summarizes each service as delivered, short or absent' do
      album = create_catalog_album('9780000000012', tracks: 2, services: %i[spotify apple_music])
      album.apple_music_album.update!(total_tracks: 3)

      states = build(album).service_rows.to_h { |row| [row.service.key, row.state] }

      assert_equal({ spotify: :delivered, apple_music: :short, ytmusic: :absent, line_music: :absent }, states)
    end

    test 'treats a service lacking a track found elsewhere as short, the same way the list does' do
      album = create_catalog_album('9780000000015', tracks: 2, services: %i[spotify line_music])
      album.line_music_tracks.last.destroy!
      album.line_music_album.update!(total_tracks: 1)
      rows = build(album).service_rows
      states = rows.to_h { |row| [row.service.key, row.state] }

      assert_equal [:short, 1, 2], [rows.last.state, rows.last.fetched, rows.last.total]
      assert_equal AlbumCatalog.new([album]).delivery(album), states
    end

    test 'reports fetched and total track counts and the external url' do
      album = create_catalog_album('9780000000013', tracks: 2, services: %i[spotify])
      album.spotify_album.update!(url: 'https://open.spotify.com/album/x')

      row = build(album).service_rows.first

      assert_equal [2, 2], [row.fetched, row.total]
      assert_equal 'https://open.spotify.com/album/x', row.url
      assert_nil build(album).service_rows.last.album_record
    end

    test 'lists original songs on each row and counts tracks that still lack them' do
      album = create_catalog_album('9780000000014', tracks: 2, services: %i[spotify])
      album.tracks.in_album_order.first.original_songs << create_admin_original_song('MATRIX-001')

      matrix = build(album)

      assert_equal ['MATRIX-001'], matrix.rows.first.original_songs.map(&:code)
      assert_equal 1, matrix.missing_original_songs_count
    end

    private

    def build(album)
      Album.preload_display_titles([album])
      tracks = album.tracks.in_album_order.includes(:original_songs)
      AlbumMatrix.new(album:, tracks:)
    end
  end
end
