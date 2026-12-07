# frozen_string_literal: true

require 'test_helper'

module Admin
  class RowsTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    test 'describes albums with circle, delivery and missing original songs' do
      album = create_catalog_album('9791000000010', tracks: 2, services: %i[spotify apple_music ytmusic], circle: 'Rows Circle', name: 'Rows Album')
      album.ytmusic_album.update!(total_tracks: 3, distributed_on: Date.new(2026, 9, 30))
      album.tracks.first.original_songs << create_admin_original_song('ROWS-001')

      rows = Rows::Albums.new([album])

      assert_equal 'Rows Album', rows.value(album, :display_name)
      assert_equal '9791000000010', rows.sub(album)
      assert_equal 'Rows Circle', rows.value(album, :circle_name)
      assert_equal({ spotify: :delivered, apple_music: :delivered, ytmusic: :short, line_music: :absent }, rows.value(album, :delivery))
      assert_equal 2, rows.value(album, :tracks_count)
      assert_equal 1, rows.value(album, :missing_original_songs_count)
      assert_equal Date.new(2026, 9, 30), rows.value(album, :distributed_on)
    end

    test 'ignores Spotify albums kept only as history' do
      album = create_catalog_album('9791000000020', services: %i[spotify])
      SpotifyAlbum.unscoped.find_by!(album:).update!(active: false)

      assert_equal :absent, Rows::Albums.new([album]).value(album, :delivery).fetch(:spotify)
    end

    test 'describes tracks with album, delivery and original song titles' do
      album = create_catalog_album('9791000000030', tracks: 2, services: %i[spotify], circle: 'Rows Circle', name: 'Rows Album')
      apple_track = album.tracks.order(:isrc).first
      create_service_album(:apple_music, album, [apple_track], name: 'Rows Album')
      %w[ROWS-B ROWS-A].each { |code| apple_track.original_songs << create_admin_original_song(code, title: "Title #{code}", original_code: 'ROWS') }

      rows = Rows::Tracks.new(album.tracks.order(:isrc))
      first, second = rows.records

      assert_equal 'Rows Album 1', rows.value(first, :display_name)
      assert_equal 'Rows Album', rows.sub(first)
      assert_equal 'Rows Circle', rows.value(first, :circle_name)
      assert_equal ['Title ROWS-A', 'Title ROWS-B'], rows.value(first, :original_song_titles)
      assert_equal({ spotify: :delivered, apple_music: :delivered, ytmusic: :absent, line_music: :absent }, rows.value(first, :delivery))
      assert_equal :absent, rows.value(second, :delivery).fetch(:apple_music)
      assert_empty rows.value(second, :original_song_titles)
    end

    test 'describes streaming albums and tracks of every service' do
      album = create_catalog_album('9791000000040', tracks: 2, circle: 'Rows Circle', name: 'Rows Album')

      StreamingService.all.each do |service|
        service.album_class.unscoped.find_by!(album:).update!(total_tracks: 3)
        album_rows = Rows::StreamingAlbums.new(service.album_class.unscoped.where(name: 'Rows Album'))
        service_album = album_rows.records.sole

        assert_equal '9791000000040', album_rows.sub(service_album)
        assert_equal 'Rows Circle', album_rows.value(service_album, :circle_name)
        assert_equal [2, 3], album_rows.value(service_album, :tracks_ratio)

        track_rows = Rows::StreamingTracks.new(service.track_class.unscoped.where(name: 'Rows Album 1'))
        service_track = track_rows.records.sole

        assert_equal 'Rows Album', track_rows.sub(service_track)
        assert_equal 'Rows Circle', track_rows.value(service_track, :circle_name)
        assert_equal '9791000000040-1', track_rows.value(service_track, :isrc)
      end
    end

    test 'describes circles, originals and original songs with their counts' do
      album = create_catalog_album('9791000000050', circle: 'Rows Count Circle')
      album.ytmusic_album.update!(distributed_on: Date.new(2026, 7, 29))
      circle = album.circles.sole
      song = create_admin_original_song('ROWS-COUNT', original_code: 'ROWS-O')
      album.tracks.sole.original_songs << song

      circles = Rows::Circles.new([circle])
      originals = Rows::Originals.new([song.original])
      original_songs = Rows::OriginalSongs.new([song])

      assert_equal 1, circles.value(circle, :albums_count)
      assert_equal Date.new(2026, 7, 29), circles.value(circle, :latest_distributed_on)
      assert_equal 1, originals.value(song.original, :original_songs_count)
      assert_equal 1, original_songs.value(song, :arrangements_count)
      assert_equal 'ROWS-O / トラック 1', I18n.with_locale(:ja) { original_songs.sub(song) }
    end

    test 'reads a page with the same number of queries regardless of its size' do
      3.times { |index| create_catalog_album("979100000006#{index}", tracks: 2, circle: "Rows Circle #{index}") }
      albums = Album.where('jan_code LIKE ?', '979100000006%')

      assert_equal count_album_row_queries(albums.limit(1)), count_album_row_queries(albums)
      assert_equal count_track_row_queries(Track.where(jan_code: albums.limit(1).pluck(:jan_code))),
                   count_track_row_queries(Track.where(jan_code: albums.pluck(:jan_code)))
    end

    private

    def count_album_row_queries(scope)
      records = scope.to_a
      capture_sql_count { read_all(Rows::Albums.new(records), %i[display_name circle_name delivery tracks_count missing_original_songs_count distributed_on]) }
    end

    def count_track_row_queries(scope)
      records = scope.to_a
      capture_sql_count { read_all(Rows::Tracks.new(records), %i[display_name circle_name delivery original_song_titles]) }
    end

    def read_all(rows, names)
      rows.records.each do |record|
        names.each { |name| rows.value(record, name) }
        rows.sub(record)
        rows.image_url(record)
      end
    end

    def capture_sql_count(&)
      count = 0
      counter = ->(_name, _start, _finish, _id, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
      count
    end
  end
end
