# frozen_string_literal: true

require 'test_helper'

module Admin
  class ResourcesControllerTest < ActionDispatch::IntegrationTest
    test 'lists a registered resource' do
      get admin_resources_url('albums')

      assert_response :success
      assert_select 'h1', 'アルバム'
      assert_select 'th', 'JANコード'
      assert_select 'th', '東方'
      assert_equal(
        ['YouTube Music配信日', 'JANコード', 'サークル', 'Spotifyアルバム名', 'Apple Musicアルバム名', 'YouTube Musicアルバム名', 'LINE MUSICアルバム名', '東方', '操作'],
        css_select('thead th').map { it.text.squish }
      )
      assert_select 'table.admin-table thead th[scope=?]', 'col', count: 9
      assert_select '.admin-filter-field label', text: '未配信'
      assert_select '.admin-filter-field label', text: '原曲'
      assert_select 'select[name=?][onchange=?]', 'filters[not_delivered]', 'this.form.requestSubmit()'
      assert_select 'select[name=?][onchange=?]', 'filters[tracks_original_songs]', 'this.form.requestSubmit()'
      assert_select 'select[name=?] option', 'filters[not_delivered]', text: 'Apple Music未配信'
      assert_select 'select[name=?] option', 'filters[tracks_original_songs]', text: '未設定の楽曲あり'
      assert_select 'a[href=?]', admin_resource_action_path('albums', 'change_touhou_flag'), text: '東方フラグを変更'
      assert_select '.admin-action-menu summary', text: 'アクション'
      assert_select '.admin-resource-index-albums .admin-table'
      assert_select '.admin-list-toolbar'
      assert_select 'details.admin-filter-disclosure[data-controller=?][open] summary', 'admin-filter-disclosure', text: 'フィルター'
      assert_select '.admin-search-field label[for=?]', 'q', text: 'キーワード'
      assert_select '.admin-search-form .admin-record-count', count: 0
      assert_select '.admin-search-form .admin-view-mode-bar', count: 0
      assert_select '.admin-result-toolbar .admin-record-count', text: /表示中/
      assert_select 'table'
      assert_select 'form.admin-search-form button[name]', count: 0
      assert_select '.admin-result-toolbar .admin-view-mode-bar a[aria-current=?]', 'page', count: 1
      assert_select '[data-admin-infinite-scroll-target="status"][aria-live="polite"]'
      assert_select 'button[data-admin-infinite-scroll-target="retry"][hidden]', text: '再試行'
    end

    test 'explains when a resource search has no matching results' do
      get admin_resources_url('albums'), params: {
        q: 'definitely-no-admin-record-9d3f2f',
        filters: { not_delivered: '', circle_status: '', tracks_original_songs: '' }
      }

      assert_response :success
      assert_select '.admin-table-empty-state strong', '条件に一致するレコードがありません。'
      assert_select '.admin-table-empty-state p', text: /検索語やフィルターを変更/
      assert_select '.admin-table-empty-state a[href=?]', admin_resources_path('albums'), text: '解除'
      assert_select '.admin-table-empty', text: 'レコードがありません。', count: 0
      assert_select '.admin-filter-chip', count: 1
      assert_select '.admin-filter-chip', text: /検索語.*definitely-no-admin-record-9d3f2f/
    end

    test 'lists youtube music and line music album names on albums index' do
      album = Album.create!(jan_code: '9777777777766')
      YtmusicAlbum.create!(
        album:,
        browse_id: 'ytmusic-admin-album',
        name: 'Admin YouTube Music Album',
        payload: {}
      )
      LineMusicAlbum.create!(
        album:,
        line_music_id: 'line-music-admin-album',
        name: 'Admin LINE MUSIC Album',
        payload: {}
      )

      get admin_resources_url('albums'), params: { q: album.jan_code }

      assert_response :success
      assert_select 'th', text: 'YouTube Musicアルバム名'
      assert_select 'th', text: 'LINE MUSICアルバム名'
      assert_select 'tr.admin-clickable-row[data-controller=?]', 'admin-clickable-row'
      assert_select 'tr.admin-clickable-row[data-admin-clickable-row-href-value=?]', admin_resource_path('albums', album)
      assert_select 'tr.admin-clickable-row[tabindex="0"][data-action*="keydown->admin-clickable-row#openWithKeyboard"]', count: 1
      assert_select 'td', text: 'Admin YouTube Music Album'
      assert_select 'td', text: 'Admin LINE MUSIC Album'
    end

    test 'shows youtube music distribution date on album and track screens' do
      album = Album.create!(jan_code: '9777777777767')
      track = Track.create!(album:, isrc: 'JPABC260767')
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: 'ytmusic-admin-distribution-date-index',
        name: 'Admin YouTube Music Distribution Date',
        distributed_on: Date.new(2026, 7, 30),
        payload: {}
      )

      get admin_resources_url('ytmusic_albums'), params: { q: ytmusic_album.browse_id }

      assert_response :success
      assert_equal(
        ['配信日', '名前', 'サークル', 'JANコード', 'リリース年', '楽曲取得', '総トラック数', 'Browse ID', '操作'],
        css_select('thead th').map { it.text.squish }
      )
      assert_select 'tbody td:first-child', text: '2026-07-30'

      get admin_resources_url('albums'), params: { q: album.jan_code }

      assert_response :success
      assert_equal 'YouTube Music配信日', css_select('thead th').first.text.squish
      assert_select 'tbody td:first-child', text: '2026-07-30'

      get admin_resource_url('albums', album)

      assert_response :success
      assert_select '.admin-detail-table th', text: 'YouTube Music配信日'
      assert_select '.admin-detail-table td', text: '2026-07-30'

      get admin_resources_url('tracks'), params: { q: track.isrc }

      assert_response :success
      assert_equal 'YouTube Music配信日', css_select('thead th').first.text.squish
      assert_select 'tbody td:first-child', text: '2026-07-30'

      get admin_resource_url('tracks', track)

      assert_response :success
      assert_select '.admin-detail-table th', text: 'YouTube Music配信日'
      assert_select '.admin-detail-table td', text: '2026-07-30'
    end

    test 'shows a LINE MUSIC catalog shortage beside the album name' do
      album = Album.create!(jan_code: '9777777777765')
      3.times { |index| Track.create!(album:, isrc: "JPABC2601#{index}") }
      LineMusicAlbum.create!(
        album:,
        line_music_id: 'line-music-admin-shortage',
        name: 'Admin LINE MUSIC Shortage Album',
        total_tracks: 2,
        payload: {}
      )

      get admin_resources_url('albums'), params: { q: album.jan_code }

      assert_response :success
      assert_select '.admin-line-music-album-value .admin-index-record-link', text: 'Admin LINE MUSIC Shortage Album'
      assert_select '.admin-line-music-album-value .badge-warning', text: '1曲未配信'
    end

    test 'shows the unavailable catalog track on a LINE MUSIC album detail page' do
      album = Album.create!(jan_code: '9777777777764')
      first_available_track = Track.create!(album:, isrc: 'JPABC260101')
      unavailable_track = Track.create!(album:, isrc: 'JPABC260102')
      second_available_track = Track.create!(album:, isrc: 'JPABC260103')
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'line-music-admin-shortage-detail',
        name: 'Admin LINE MUSIC Shortage Detail',
        total_tracks: 2,
        payload: {}
      )
      apple_music_album = AppleMusicAlbum.create!(
        album:,
        apple_music_id: 'apple-music-admin-shortage-detail',
        name: 'Admin Apple Music Shortage Detail',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 3,
        payload: {}
      )
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-shortage-detail',
        album_type: 'album',
        name: 'Admin Spotify Shortage Detail',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 3,
        payload: {}
      )
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: 'ytmusic-admin-shortage-detail',
        name: 'Admin YouTube Music Shortage Detail',
        total_tracks: 3,
        payload: {}
      )
      AppleMusicTrack.create!(
        album:,
        track: unavailable_track,
        apple_music_album:,
        apple_music_id: 'apple-music-admin-unavailable-track',
        name: '語り ～ 再会、そして――',
        label: Album::TOUHOU_MUSIC_LABEL,
        url: '',
        disc_number: 1,
        track_number: 2,
        payload: {}
      )
      YtmusicTrack.create!(
        album:,
        track: unavailable_track,
        ytmusic_album:,
        video_id: 'ytmusic-admin-unavailable-track',
        playlist_id: 'ytmusic-admin-unavailable-playlist',
        name: '語り ～ 再会、そして――',
        url: '',
        track_number: 2,
        payload: {}
      )
      SpotifyTrack.create!(
        album:,
        track: unavailable_track,
        spotify_album:,
        spotify_id: 'spotify-admin-unavailable-track',
        name: 'Narrative - Reunite, and......',
        label: Album::TOUHOU_MUSIC_LABEL,
        url: '',
        disc_number: 1,
        track_number: 2,
        payload: {}
      )
      [first_available_track, second_available_track].each_with_index do |track, index|
        LineMusicTrack.create!(
          album:,
          track:,
          line_music_album:,
          line_music_id: "line-music-admin-shortage-track-#{index}",
          name: "Available LINE Track #{index}",
          url: '',
          disc_number: 1,
          track_number: index + 1,
          payload: {}
        )
      end

      get admin_resource_url('line_music_albums', line_music_album)

      assert_response :success
      assert_select 'th', text: 'LINE MUSIC配信差分'
      assert_select '.admin-catalog-availability-counts', text: 'LINE MUSIC 2曲 / カタログ 3曲'
      assert_select '.admin-catalog-availability .badge-warning', text: '1曲未配信'
      assert_select 'th', text: 'LINE MUSIC未配信楽曲'
      assert_select '.admin-unavailable-track-panel[aria-labelledby]'
      assert_select '.admin-unavailable-track-heading', text: 'LINE MUSICで確認できない楽曲'
      assert_select '.admin-unavailable-track-summary', text: 'カタログ3曲のうち2曲をLINE MUSICで確認しました。下記の楽曲はLINE MUSICのアルバムに含まれていません。'
      assert_select '.admin-unavailable-track-item' do
        assert_select '.admin-unavailable-track-source', text: 'Apple Music表記'
        assert_select '.admin-unavailable-track-title', text: '語り ～ 再会、そして――'
        assert_select '.admin-unavailable-track-alternate-titles dt', text: 'YouTube Music表記', count: 0
        assert_select '.admin-unavailable-track-alternate-titles dt', text: 'Spotify表記'
        assert_select '.admin-unavailable-track-alternate-titles dd', text: 'Narrative - Reunite, and......'
        assert_select '.admin-unavailable-track-metadata', text: %r{ディスク1 / トラック2}
        assert_select '.admin-unavailable-track-metadata', text: /ISRC: JPABC260102/
        assert_select 'a[href=?]', admin_resource_path('tracks', unavailable_track), text: '楽曲詳細を見る'
      end
    end

    test 'searches albums by streaming service album names' do
      matching_album = Album.create!(jan_code: '9777777777768')
      other_album = Album.create!(jan_code: '9777777777769')
      AppleMusicAlbum.create!(
        album: matching_album,
        apple_music_id: 'apple-admin-search-match',
        name: 'Admin Searchable Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      AppleMusicAlbum.create!(
        album: other_album,
        apple_music_id: 'apple-admin-search-other',
        name: 'Other Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      get admin_resources_url('albums'), params: { q: 'Searchable Apple' }

      assert_response :success
      assert_select 'td', text: matching_album.jan_code
      assert_select 'td', { text: other_album.jan_code, count: 0 }
    end

    test 'searches streaming albums by related circle name' do
      matching_circle = Circle.create!(name: 'Admin Search Circle')
      other_circle = Circle.create!(name: 'Admin Other Circle')
      matching_album = Album.create!(jan_code: '9777777777770')
      other_album = Album.create!(jan_code: '9777777777771')
      matching_album.circles << matching_circle
      other_album.circles << other_circle
      matching_spotify_album = SpotifyAlbum.create!(
        album: matching_album,
        spotify_id: 'spotify-admin-circle-search-match',
        album_type: 'album',
        name: 'Circle Search Match Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      other_spotify_album = SpotifyAlbum.create!(
        album: other_album,
        spotify_id: 'spotify-admin-circle-search-other',
        album_type: 'album',
        name: 'Circle Search Other Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      get admin_resources_url('spotify_albums'), params: { q: matching_circle.name }

      assert_response :success
      assert_select 'td', text: matching_spotify_album.name
      assert_select 'td', { text: other_spotify_album.name, count: 0 }
    end

    test 'searches streaming tracks by service album and circle names' do
      circle = Circle.create!(name: 'Admin Track Search Circle')
      matching_album = Album.create!(jan_code: '9777777777772')
      other_album = Album.create!(jan_code: '9777777777773')
      matching_album.circles << circle
      matching_track = Track.create!(album: matching_album, isrc: 'JPABC260006')
      other_track = Track.create!(album: other_album, isrc: 'JPABC260007')
      matching_spotify_album = SpotifyAlbum.create!(
        album: matching_album,
        spotify_id: 'spotify-admin-track-search-album',
        album_type: 'album',
        name: 'Admin Track Search Service Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      other_spotify_album = SpotifyAlbum.create!(
        album: other_album,
        spotify_id: 'spotify-admin-track-search-other-album',
        album_type: 'album',
        name: 'Other Service Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      matching_spotify_track = SpotifyTrack.create!(
        album: matching_album,
        track: matching_track,
        spotify_album: matching_spotify_album,
        spotify_id: 'spotify-admin-track-search-match',
        name: 'Admin Track Search Match',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )
      other_spotify_track = SpotifyTrack.create!(
        album: other_album,
        track: other_track,
        spotify_album: other_spotify_album,
        spotify_id: 'spotify-admin-track-search-other',
        name: 'Admin Track Search Other',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('spotify_tracks'), params: { q: 'Search Service Album' }

      assert_response :success
      assert_select 'td', text: matching_spotify_track.name
      assert_select 'td', { text: other_spotify_track.name, count: 0 }

      get admin_resources_url('spotify_tracks'), params: { q: circle.name }

      assert_response :success
      assert_select 'td', text: matching_spotify_track.name
      assert_select 'td', { text: other_spotify_track.name, count: 0 }
    end

    test 'shows streaming service top links on album index pages' do
      get admin_resources_url('albums')

      assert_response :success
      assert_select '.admin-page-actions .admin-external-link-menu summary', text: '外部リンク'
      assert_select '.admin-page-actions .admin-external-link-menu a', count: 4
      assert_select '.admin-page-actions .admin-external-link-menu a[href=?]', 'https://open.spotify.com/', text: 'Spotify'
      assert_select '.admin-page-actions .admin-external-link-menu a[href=?]', 'https://music.apple.com/jp/browse', text: 'Apple Music'
      assert_select '.admin-page-actions .admin-external-link-menu a[href=?]', 'https://music.youtube.com/', text: 'YouTube Music'
      assert_select '.admin-page-actions .admin-external-link-menu a[href=?]', 'https://music.line.me/webapp', text: 'LINE MUSIC'

      get admin_resources_url('spotify_albums')

      assert_response :success
      assert_select '.admin-page-actions .admin-external-link-menu a', count: 1
      assert_select '.admin-page-actions .admin-external-link-menu a[href=?]', 'https://open.spotify.com/', text: 'Spotify'
    end

    test 'links streaming album names to each service resource with service artwork' do
      album = Album.create!(jan_code: '9777777777767')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-service-artwork',
        album_type: 'album',
        name: 'Admin Spotify Artwork Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: { 'images' => [{ 'url' => 'https://example.test/spotify-cover.jpg' }] }
      )
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'line-music-admin-service-artwork',
        name: 'Admin LINE Artwork Album',
        payload: { 'image_url' => 'https://example.test/line-cover.jpg' }
      )

      get admin_resources_url('albums'), params: { q: album.jan_code }

      assert_response :success
      assert_select 'a[href=?].admin-index-record-link .admin-value-label', admin_resource_path('spotify_albums', spotify_album), text: spotify_album.name
      assert_select 'a[href=?].admin-index-record-link img[src=?][alt=?]', admin_resource_path('spotify_albums', spotify_album), 'https://example.test/spotify-cover.jpg', spotify_album.name
      assert_select 'a[href=?].admin-index-record-link .admin-value-label', admin_resource_path('line_music_albums', line_music_album), text: line_music_album.name
      assert_select 'a[href=?].admin-index-record-link img[src=?][alt=?]', admin_resource_path('line_music_albums', line_music_album), 'https://example.test/line-cover.jpg', line_music_album.name
      assert_select 'a[href=?].admin-index-record-link img[src=?]', admin_resource_path('line_music_albums', line_music_album), 'https://example.test/spotify-cover.jpg', count: 0
    end

    test 'filters albums with tracks missing original songs' do
      missing_album = Album.create!(jan_code: '9777777777931')
      linked_album = Album.create!(jan_code: '9777777777932')
      Track.create!(album: missing_album, isrc: 'JPABC260531')
      linked_track = Track.create!(album: linked_album, isrc: 'JPABC260532')
      original = Original.create!(
        code: 'ADMIN-ALBUM-ORIGINAL',
        title: 'Admin Album Original',
        short_title: 'Album Admin',
        original_type: 'other',
        series_order: 1.0
      )
      original_song = OriginalSong.create!(
        code: 'ADMIN-ALBUM-ORIGINAL-001',
        original:,
        title: 'Admin Album Original Song',
        composer: 'ZUN',
        track_number: 1
      )
      TracksOriginalSong.create!(track: linked_track, original_song:)

      get admin_resources_url('albums'), params: { q: '977777777793', filters: { tracks_original_songs: 'missing' } }

      assert_response :success
      assert_select 'select[name=?] option[selected]', 'filters[tracks_original_songs]', text: '未設定の楽曲あり'
      assert_select '.admin-filter-chip', text: /原曲/
      assert_select '.admin-filter-chip', text: /未設定の楽曲あり/
      assert_select '.admin-filter-chip', text: /検索語/
      assert_select '.admin-filter-chip', text: /977777777793/
      assert_select 'td', text: missing_album.jan_code
      assert_select 'td', { text: linked_album.jan_code, count: 0 }
    end

    test 'shows relations on detail page' do
      album = Album.create!(jan_code: '9777777777777')
      Track.create!(album:, isrc: 'JPABC260003')

      get admin_resource_url('albums', album)

      assert_response :success
      assert_select 'h2', '概要'
      assert_select 'h2', 'すべての項目'
      assert_select '.admin-record-overview'
      assert_select '.admin-danger-zone form[data-turbo-confirm]', count: 1
      assert_includes css_select('.admin-danger-zone form[data-turbo-confirm]').first['data-turbo-confirm'], 'アルバム「9777777777777」'
      assert_select 'h2', '関連'
      assert_select '.admin-relation-header', /楽曲/
      assert_select 'a[href=?]', admin_resource_path('tracks', album.tracks.first), text: '詳細'
    end

    test 'adds and removes editable through relations' do
      album = Album.create!(jan_code: '9777777777774')
      circle = Circle.create!(name: 'Admin Relation Editable Circle')

      get admin_resource_url('albums', album)

      assert_response :success
      assert_select 'form[action=?]', admin_resource_relation_path('albums', album, 'circles')
      assert_select 'input[name=?][placeholder=?]', 'related_query', 'ID・コード・名前で検索'
      assert_select '.admin-relation-search .admin-icon', count: 1

      assert_difference('album.circles.count', 1) do
        post admin_resource_relation_url('albums', album, 'circles'), params: { related_query: circle.name }
      end
      assert_redirected_to admin_resource_path('albums', album)

      assert_difference('album.circles.count', -1) do
        delete admin_resource_relation_record_url('albums', album, 'circles', circle)
      end
      assert_redirected_to admin_resource_path('albums', album)
    end

    test 'does not add a relation when the query matches several records' do
      album = Album.create!(jan_code: '9777777777775')
      Circle.create!(name: 'Ambiguous Circle East')
      Circle.create!(name: 'Ambiguous Circle West')

      assert_no_difference('CirclesAlbum.count') do
        post admin_resource_relation_url('albums', album, 'circles'), params: { related_query: 'Ambiguous Circle' }
      end
      assert_redirected_to admin_resource_path('albums', album)
      assert_match(/2件/, flash[:alert])
    end

    test 'adds the exact match when other records partially match' do
      album = Album.create!(jan_code: '9777777777776')
      circle = Circle.create!(name: 'Exact Circle')
      Circle.create!(name: 'Exact Circle Extended')

      assert_difference('album.circles.count', 1) do
        post admin_resource_relation_url('albums', album, 'circles'), params: { related_query: circle.name }
      end
      assert_equal [circle], album.circles.reload.to_a
    end

    test 'lists a record once when it has several matching associations' do
      album = Album.create!(jan_code: '9777777777773')
      %w[East West].each { |name| album.circles << Circle.create!(name: "Duplicated Row Circle #{name}") }
      SpotifyAlbum.create!(album:, spotify_id: 'spotify-duplicated-row', album_type: 'album', name: 'Duplicated Row Album', label: Album::TOUHOU_MUSIC_LABEL, total_tracks: 1)

      %w[albums spotify_albums].each do |resource|
        get admin_resources_url(resource), params: { q: '9777777777773' }

        assert_select 'tbody tr.admin-clickable-row', count: 1
      end
    end

    test 'hides join relation and shows original title on original song relation' do
      album = Album.create!(jan_code: '9777777777778')
      track = Track.create!(album:, isrc: 'JPABC260005')
      original = Original.create!(
        code: 'ADMIN-RELATION-ORIGINAL',
        title: 'Admin Relation Original',
        short_title: 'Relation Original',
        original_type: 'other',
        series_order: 1.0
      )
      original_song = OriginalSong.create!(
        code: 'ADMIN-RELATION-ORIGINAL-001',
        original:,
        title: 'Admin Relation Original Song',
        composer: 'ZUN',
        track_number: 1
      )
      TracksOriginalSong.create!(track:, original_song:)

      get admin_resource_url('tracks', track)

      assert_response :success
      assert_select '.admin-relation-header', /原曲/
      assert_select '.admin-relation-header', { text: /楽曲・原曲/, count: 0 }
      assert_select '.admin-relation-record-label', text: 'Admin Relation Original Song'
      assert_select '.admin-relation-record-meta', text: '原作: Admin Relation Original / トラック 1'
    end

    test 'lists tracks by jan code and shows album name on detail' do
      older_album = Album.create!(jan_code: '9777777777901')
      newer_album = Album.create!(jan_code: '9777777777902')
      older_track = Track.create!(album: older_album, isrc: 'JPABC260501')
      newer_track = Track.create!(album: newer_album, isrc: 'JPABC260502')
      SpotifyAlbum.create!(
        album: newer_album,
        spotify_id: 'spotify-admin-track-detail-album',
        album_type: 'album',
        name: 'Admin Track Detail Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      get admin_resources_url('tracks'), params: { q: '977777777790' }

      assert_response :success
      assert_select '.admin-filter-field label', text: '未取得'
      assert_select '.admin-filter-field label', text: '原曲数'
      assert_select 'select[name=?][onchange=?]', 'filters[missing_streaming_track]', 'this.form.requestSubmit()'
      assert_select 'select[name=?][onchange=?]', 'filters[original_songs_count]', 'this.form.requestSubmit()'
      assert_select 'select[name=?] option', 'filters[original_songs_count]', text: '0曲'
      assert_select 'th', text: '配信取得'
      row_jan_codes = css_select('tbody tr').map { |row| row.css('td')[4].text.squish }

      assert_equal [newer_track.jan_code, older_track.jan_code], row_jan_codes
      assert_select 'a.admin-streaming-status-badge', text: 'Spotify未取得'
      assert_select 'a[href=?].admin-streaming-status-badge', admin_resources_path('tracks', filters: { missing_streaming_track: :apple_music }), text: 'Apple Music未取得'

      get admin_resource_url('tracks', newer_track)

      assert_response :success
      assert_select '.admin-detail-table th', text: 'アルバム名'
      assert_select '.admin-detail-table th', text: '配信取得'
      assert_empty css_select('.admin-detail-table th:not([scope="row"])')
      assert_select '.admin-detail-table td', text: 'Admin Track Detail Album'
    end

    test 'sorts admin resource index by sortable database columns' do
      lower_album = Album.create!(jan_code: '9777777777851')
      upper_album = Album.create!(jan_code: '9777777777852')
      lower_spotify_album = SpotifyAlbum.create!(
        album: lower_album,
        spotify_id: 'spotify-admin-sort-lower',
        album_type: 'album',
        name: 'Admin Sort A Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      upper_spotify_album = SpotifyAlbum.create!(
        album: upper_album,
        spotify_id: 'spotify-admin-sort-upper',
        album_type: 'album',
        name: 'Admin Sort Z Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      get admin_resources_url('spotify_albums'), params: { q: 'Admin Sort', sort: 'name', direction: 'asc' }

      assert_response :success
      assert_select 'a.admin-sort-link.is-active[aria-sort=?]', 'ascending', text: '名前'
      row_names = css_select('tbody tr').map { |row| row.css('td').first.text.squish }

      assert_equal [lower_spotify_album.name, upper_spotify_album.name], row_names

      get admin_resources_url('spotify_albums'), params: { q: 'Admin Sort', sort: 'name', direction: 'desc' }

      assert_response :success
      row_names = css_select('tbody tr').map { |row| row.css('td').first.text.squish }

      assert_equal [upper_spotify_album.name, lower_spotify_album.name], row_names
    end

    test 'lists original songs by code and filters them by original type and original' do
      windows_original = Original.create!(
        code: 'ADMIN-ORIGINAL-FILTER-WINDOWS',
        title: 'Windows Original',
        short_title: 'Windows',
        original_type: 'windows',
        series_order: 1.0
      )
      pc98_original = Original.create!(
        code: 'ADMIN-ORIGINAL-FILTER-PC98',
        title: 'PC-98 Original',
        short_title: 'PC-98',
        original_type: 'pc98',
        series_order: 2.0
      )
      later_song = OriginalSong.create!(
        code: 'ADMIN-ORIGINAL-FILTER-002',
        original: windows_original,
        title: 'Later Original Song',
        composer: 'ZUN',
        track_number: 2
      )
      earlier_song = OriginalSong.create!(
        code: 'ADMIN-ORIGINAL-FILTER-001',
        original: pc98_original,
        title: 'Earlier Original Song',
        composer: 'ZUN',
        track_number: 1
      )

      get admin_resources_url('original_songs')

      assert_response :success
      row_codes = css_select('tbody tr').map { |row| row.css('td').first.text.squish }

      assert_equal [earlier_song.code, later_song.code], row_codes
      assert_select '.admin-filter-field label', text: '原作種別'
      assert_select '.admin-filter-field label', text: '原作'
      assert_select '.admin-filter-combobox[data-controller=?]', 'admin-association-select', count: 2
      assert_select '[data-admin-association-select-multiple-value=?]', 'true', count: 2
      assert_select 'input[type=search][role=?][id=?]', 'combobox', 'filters_original_type'
      assert_select 'input[type=search][role=?][id=?]', 'combobox', 'filters_original'
      assert_select '.admin-association-combobox-frame .admin-icon[stroke-width=?][stroke-linecap=?][stroke-linejoin=?]',
                    '2', 'round', 'round', count: 2
      original_filter = css_select('.admin-filter-combobox').find { |combobox| combobox.at_css('#filters_original') }
      visible_children = original_filter.element_children.filter_map { |child| child['class'] }

      assert_equal %w[admin-association-combobox-frame admin-association-selected], visible_children
      assert_select '#filters_original_listbox [role=option][data-value=?][data-label=?]', windows_original.code, "#{windows_original.code} / #{windows_original.short_title}"
      assert_select '#filters_original_type_listbox [role=option][data-value=?][data-label=?]', 'windows', Original::TYPE_LABELS.fetch(:windows)

      group_labels = css_select('#filters_original_listbox [data-admin-association-select-option-group]').map { |group| group['aria-label'] }
      expected_group_labels = Original.original_types.keys.filter_map do |original_type|
        Original::TYPE_LABELS.fetch(original_type.to_sym) if Original.exists?(original_type:)
      end

      assert_equal expected_group_labels, group_labels
      css_select('#filters_original_listbox [data-admin-association-select-option-group]').each do |group|
        codes = group.css('[role=option]').map { |option| option['data-value'] }

        assert_equal codes.sort, codes
      end

      get admin_resources_url('original_songs'), params: { filters: { original_type: %w[windows pc98] } }

      assert_response :success
      assert_select 'input[type=hidden][name=?][value=?]', 'filters[original_type][]', 'windows'
      assert_select 'input[type=hidden][name=?][value=?]', 'filters[original_type][]', 'pc98'
      assert_select 'td', text: later_song.code
      assert_select 'td', text: earlier_song.code

      get admin_resources_url('original_songs'), params: { filters: { original: [pc98_original.code, windows_original.code] } }

      assert_response :success
      assert_select 'input[type=hidden][name=?][value=?]', 'filters[original][]', pc98_original.code
      assert_select 'input[type=hidden][name=?][value=?]', 'filters[original][]', windows_original.code
      assert_select '.admin-filter-chip', text: %r{原作.*#{pc98_original.code} / #{pc98_original.short_title}.*#{windows_original.code} / #{windows_original.short_title}}
      assert_select 'td', text: earlier_song.code
      assert_select 'td', text: later_song.code
    end

    test 'sorts circles by added date descending with a stable tie breaker' do
      older_time = Time.zone.local(2026, 1, 1, 12, 0, 0)
      newer_time = Time.zone.local(2026, 2, 1, 12, 0, 0)
      older_circle = Circle.create!(name: 'Admin Older Circle', created_at: older_time, updated_at: older_time)
      newer_circle = Circle.create!(name: 'Admin Newer Circle', created_at: newer_time, updated_at: newer_time)

      get admin_resources_url('circles'), params: { sort: 'created_at', direction: 'desc' }

      assert_response :success
      assert_select 'th', text: '追加日時'
      assert_select 'a.admin-sort-link.is-active[aria-sort=?]', 'descending', text: '追加日時'
      row_names = css_select('tbody tr').map { |row| row.css('td').first.text.squish }

      assert_equal [newer_circle.name, older_circle.name], row_names
    end

    test 'filters tracks by missing streaming service' do
      missing_album = Album.create!(jan_code: '9777777777911')
      delivered_album = Album.create!(jan_code: '9777777777912')
      missing_track = Track.create!(album: missing_album, isrc: 'JPABC260511')
      delivered_track = Track.create!(album: delivered_album, isrc: 'JPABC260512')
      delivered_spotify_album = SpotifyAlbum.create!(
        album: delivered_album,
        spotify_id: 'spotify-admin-track-filter-delivered-album',
        album_type: 'album',
        name: 'Delivered Track Filter Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      SpotifyTrack.create!(
        album: delivered_album,
        track: delivered_track,
        spotify_album: delivered_spotify_album,
        spotify_id: 'spotify-admin-track-filter-delivered',
        name: 'Delivered Track Filter Song',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('tracks'), params: { q: '977777777791', filters: { missing_streaming_track: 'spotify' } }

      assert_response :success
      assert_select 'td', text: missing_track.isrc
      assert_select 'td', { text: delivered_track.isrc, count: 0 }
    end

    test 'filters tracks by original songs count' do
      missing_album = Album.create!(jan_code: '9777777777921')
      linked_album = Album.create!(jan_code: '9777777777922')
      missing_track = Track.create!(album: missing_album, isrc: 'JPABC260521')
      linked_track = Track.create!(album: linked_album, isrc: 'JPABC260522')
      original = Original.create!(
        code: 'ADMIN-ORIGINAL',
        title: 'Admin Original',
        short_title: 'Admin',
        original_type: 'other',
        series_order: 1.0
      )
      original_song = OriginalSong.create!(
        code: 'ADMIN-ORIGINAL-001',
        original:,
        title: 'Admin Original Song',
        composer: 'ZUN',
        track_number: 1
      )
      TracksOriginalSong.create!(track: linked_track, original_song:)

      get admin_resources_url('tracks'), params: { q: '977777777792', filters: { original_songs_count: 'none' } }

      assert_response :success
      assert_select 'select[name=?] option[selected]', 'filters[original_songs_count]', text: '0曲'
      assert_select 'td', text: missing_track.isrc
      assert_select 'td', { text: linked_track.isrc, count: 0 }

      get admin_resources_url('tracks'), params: { q: '977777777792', filters: { original_songs_count: 'present' } }

      assert_response :success
      assert_select 'td', text: linked_track.isrc
      assert_select 'td', { text: missing_track.isrc, count: 0 }
    end

    test 'shows all related records with track numbers' do
      album = Album.create!(jan_code: '9777777777799')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-relations',
        album_type: 'album',
        name: 'Admin Relations Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      11.times do |index|
        track = Track.create!(album:, isrc: format('JPABC2601%02d', index))
        SpotifyTrack.create!(
          album:,
          track:,
          spotify_album:,
          spotify_id: "spotify-admin-relation-track-#{index}",
          name: "Relation Track #{index + 1}",
          label: Album::TOUHOU_MUSIC_LABEL,
          disc_number: 1,
          track_number: index + 1,
          duration_ms: 180_000,
          payload: {}
        )
      end

      get admin_resource_url('spotify_albums', spotify_album)

      assert_response :success
      assert_select '.admin-relation-header', /Spotify楽曲/
      assert_select '.admin-relation-record-label', text: 'Relation Track 11'
      assert_select '.admin-relation-record-meta', text: 'ディスク 1 / トラック 11'
      assert_select '.admin-hint', 0
    end

    test 'shows external service links at the top of streaming album detail pages' do
      album = Album.create!(jan_code: '9777777777801')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-external-link',
        album_type: 'album',
        name: 'Admin Spotify External Link',
        label: Album::TOUHOU_MUSIC_LABEL,
        url: 'https://open.spotify.com/album/admin-external-link',
        payload: {}
      )
      apple_music_album = AppleMusicAlbum.create!(
        album:,
        apple_music_id: 'apple-admin-external-link',
        name: 'Admin Apple External Link',
        label: Album::TOUHOU_MUSIC_LABEL,
        url: 'https://music.apple.com/jp/album/admin-external-link',
        payload: {}
      )
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: 'ytmusic-admin-external-link',
        name: 'Admin YouTube Music External Link',
        playlist_url: 'https://music.youtube.com/playlist?list=admin-external-link',
        payload: {}
      )
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'line-admin-external-link',
        name: 'Admin LINE External Link',
        url: 'https://music.line.me/webapp/album/line-admin-external-link',
        payload: {}
      )

      assert_streaming_album_external_link('spotify_albums', spotify_album, 'Spotifyで開く', spotify_album.url)
      assert_streaming_album_external_link('apple_music_albums', apple_music_album, 'Apple Musicで開く', apple_music_album.url)
      assert_streaming_album_external_link('ytmusic_albums', ytmusic_album, 'YouTube Musicで開く', ytmusic_album.playlist_url)
      assert_streaming_album_external_link('line_music_albums', line_music_album, 'LINE MUSICで開く', line_music_album.url)
    end

    test 'shows youtube music distribution fields in Japanese' do
      album = Album.create!(jan_code: '9777777777802')
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: 'ytmusic-admin-distribution-fields',
        name: 'Admin YouTube Music Distribution Fields',
        distributed_on: Date.new(2026, 7, 30),
        youtube_published_on: Date.new(2026, 7, 29),
        original_released_on: Date.new(2026, 5, 4),
        distribution_source: 'single_track',
        distribution_stats: {},
        distribution_fetched_at: Time.zone.local(2026, 7, 30, 12, 0),
        distribution_track_metadata: [],
        payload: {}
      )

      get admin_resource_url('ytmusic_albums', ytmusic_album)

      assert_response :success
      expected_labels = [
        '配信日',
        'YouTube公開日（UTC）',
        '原盤リリース日',
        '配信日判定方法',
        '配信日判定の集計情報',
        '配信日取得日時',
        '配信日判定用の楽曲情報'
      ]

      expected_labels.each { |label| assert_select '.admin-detail-table th', text: label }
      assert_select '.admin-detail-table td', text: '単一楽曲の公開日'
    end

    test 'shows artwork and readable association labels instead of raw foreign keys' do
      circle = Circle.create!(name: 'Admin Circle')
      album = Album.create!(jan_code: '9888888888888')
      album.circles << circle
      track = Track.create!(album:, isrc: 'JPABC260004')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-artwork',
        album_type: 'album',
        name: 'Admin Artwork Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: { 'images' => [{ 'url' => 'https://example.test/cover.jpg' }] }
      )
      spotify_track = SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id: 'spotify-admin-track',
        name: 'Admin Track',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('spotify_tracks')

      assert_response :success
      assert_equal(
        ['名前', 'サークル', 'JANコード', '楽曲', 'Spotifyアルバム', 'ディスク番号', 'トラック番号', 'Spotify ID', '操作'],
        css_select('thead th').map { it.text.squish }
      )
      assert_select 'a[href=?].admin-index-record-link .admin-value-label', admin_resource_path('spotify_tracks', spotify_track), text: 'Admin Track'
      assert_select '.admin-value-with-thumb img[src=?][alt=?]', 'https://example.test/cover.jpg', 'Admin Track'
      assert_select '.admin-reference-card img', 0
      assert_select 'td', text: 'Admin Circle'
      assert_select 'a[href=?].admin-reference-card .admin-reference-label', admin_resource_path('albums', album), text: album.jan_code
      assert_select 'a[href=?].admin-reference-card .admin-reference-label', admin_resource_path('tracks', track), text: 'Admin Track'
      assert_select 'a[href=?].admin-reference-card .admin-reference-meta', admin_resource_path('tracks', track), text: /#{track.isrc}/
      assert_select 'a[href=?].admin-reference-card .admin-reference-label', admin_resource_path('spotify_albums', spotify_album), text: spotify_album.name

      get admin_resource_url('spotify_tracks', spotify_track)

      assert_response :success
      assert_select '.admin-detail-table th', text: 'JANコード'
      assert_select '.admin-detail-table th', text: '楽曲'
      assert_select '.admin-detail-table th', text: 'Spotifyアルバム'
      assert_select '.admin-detail-table th', { text: 'アルバムID', count: 0 }
      assert_select '.admin-detail-table th', { text: '楽曲ID', count: 0 }
      assert_select '.admin-detail-table th', { text: 'SpotifyアルバムID', count: 0 }
    end

    test 'uses searchable comboboxes for foreign keys and readonly service identifiers on edit' do
      album = Album.create!(jan_code: '9777777777861')
      other_album = Album.create!(jan_code: '9777777777862')
      track = Track.create!(album:, isrc: 'JPABC260861')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-edit-select-album',
        album_type: 'album',
        name: 'Admin Edit Select Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      spotify_track = SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id: 'spotify-admin-edit-readonly-track',
        name: 'Admin Edit Readonly Track',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_edit_resource_url('spotify_tracks', spotify_track)

      assert_response :success
      assert_select '.admin-association-combobox[data-controller=?]', 'admin-association-select'
      assert_select '.admin-association-combobox[data-admin-association-select-url-value=?]', admin_resource_association_options_path('spotify_tracks', 'album_id')
      assert_select '.admin-association-combobox input[type=hidden][name=?][value=?]', 'record[album_id]', album.id
      assert_select '.admin-association-combobox input[type=search][role=?][placeholder=?]', 'combobox', '変更する場合は検索'
      assert_select '.admin-association-combobox input[type=search]' do |inputs|
        assert_match(/#{album.jan_code}.+Admin Edit Select Album/, inputs.first['value'])
      end
      assert_select '.admin-association-listbox[role=?][hidden]', 'listbox'
      assert_select '.admin-association-listbox[role=?][aria-live=?]', 'listbox', 'polite', count: 3
      assert_select '[data-admin-association-select-error-text-value=?]', '候補の読み込みに失敗しました。', count: 3
      assert_select '.admin-association-option', count: 0
      assert_select '.admin-association-combobox input[type=hidden][name=?]', 'record[track_id]'
      assert_select '.admin-association-combobox input[type=hidden][name=?]', 'record[spotify_album_id]'
      assert_select 'input[name=?][readonly=?][value=?]', 'record[spotify_id]', 'readonly', spotify_track.spotify_id

      get admin_resource_association_options_url('spotify_tracks', 'album_id'), params: { q: 'Admin Edit Select' }

      assert_response :success
      options = JSON.parse(@response.body).fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal [album.id.to_s], option_values
      assert_match(/#{album.jan_code}.+Admin Edit Select Album/, options.first.fetch('label'))

      patch admin_resource_url('spotify_tracks', spotify_track), params: {
        record: {
          album_id: other_album.id,
          spotify_id: 'spotify-admin-edit-mutated-track'
        }
      }

      assert_redirected_to admin_resource_path('spotify_tracks', spotify_track)
      spotify_track.reload

      assert_equal other_album.id, spotify_track.album_id
      assert_equal 'spotify-admin-edit-readonly-track', spotify_track.spotify_id
    end

    test 'lists spotify track audio features resource with fetch action' do
      album = Album.create!(jan_code: '9777777777941')
      track = Track.create!(album:, isrc: 'JPABC260541')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-audio-feature-album',
        album_type: 'album',
        name: 'Audio Feature Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      spotify_track = SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id: 'spotify-admin-audio-feature-track',
        name: 'Audio Feature Track',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )
      SpotifyTrackAudioFeature.create!(
        track:,
        spotify_track:,
        spotify_id: spotify_track.spotify_id,
        acousticness: 0.1,
        danceability: 0.2,
        duration_ms: 180_000,
        energy: 0.3,
        instrumentalness: 0.4,
        key: 1,
        liveness: 0.5,
        loudness: -5.0,
        mode: 1,
        speechiness: 0.6,
        tempo: 128.0,
        time_signature: 4,
        valence: 0.7,
        payload: {}
      )

      get admin_resources_url('spotify_track_audio_features')

      assert_response :success
      assert_select 'h1', 'Spotify音響特徴'
      assert_select 'th', text: 'Spotify楽曲'
      assert_select 'th', text: 'テンポ'
      assert_select 'td', text: spotify_track.spotify_id
      assert_select 'a[href=?]', admin_resource_action_path('spotify_track_audio_features', 'fetch_spotify_audio_features'), text: 'Spotify オーディオ特性を取得'
    end

    test 'orders spotify track audio features like spotify tracks' do
      older_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777951',
        isrc: 'JPABC260551',
        spotify_id: 'spotify-admin-audio-feature-order-older'
      )
      newer_second_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777952',
        isrc: 'JPABC260552',
        spotify_id: 'spotify-admin-audio-feature-order-newer-second',
        track_number: 2
      )
      newer_first_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777952',
        isrc: 'JPABC260553',
        spotify_id: 'spotify-admin-audio-feature-order-newer-first',
        track_number: 1
      )

      get admin_resources_url('spotify_track_audio_features'), params: { q: '977777777795' }

      assert_response :success
      row_spotify_ids = css_select('tbody tr').map { |row| row.css('td').first.text.squish }

      assert_equal(
        [newer_first_feature.spotify_id, newer_second_feature.spotify_id, older_feature.spotify_id],
        row_spotify_ids
      )
    end

    test 'searches and filters spotify track audio features by related fields and musical characteristics' do
      matching_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777961',
        isrc: 'JPABC260561',
        spotify_id: 'spotify-admin-audio-feature-filter-match',
        spotify_album_name: 'Searchable Audio Feature Album',
        spotify_track_name: 'Searchable Audio Feature Track',
        tempo: 150.0,
        energy: 0.8,
        mode: 1
      )
      other_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777962',
        isrc: 'JPABC260562',
        spotify_id: 'spotify-admin-audio-feature-filter-other',
        spotify_album_name: 'Other Audio Feature Album',
        spotify_track_name: 'Other Audio Feature Track',
        tempo: 80.0,
        energy: 0.2,
        mode: 0
      )

      get admin_resources_url('spotify_track_audio_features'), params: {
        q: 'Searchable Audio Feature Track',
        filters: {
          audio_feature_profile: 'high_energy',
          audio_tempo: 'fast',
          audio_mode: 'major'
        }
      }

      assert_response :success
      assert_select '.admin-filter-field label', text: '特徴'
      assert_select '.admin-filter-field label', text: 'テンポ'
      assert_select '.admin-filter-field label', text: '調性'
      assert_select 'select[name=?] option[selected]', 'filters[audio_feature_profile]', text: '高エネルギー'
      assert_select 'select[name=?] option[selected]', 'filters[audio_tempo]', text: '速い（140 BPM以上）'
      assert_select 'select[name=?] option[selected]', 'filters[audio_mode]', text: 'メジャー'
      assert_select 'td', text: matching_feature.spotify_id
      assert_select 'td', { text: other_feature.spotify_id, count: 0 }

      get admin_resources_url('spotify_track_audio_features'), params: { q: matching_feature.track.isrc }

      assert_response :success
      assert_select 'td', text: matching_feature.spotify_id
      assert_select 'td', { text: other_feature.spotify_id, count: 0 }
    end

    test 'filters spotify track audio features by loudness duration time signature and data quality' do
      matching_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777971',
        isrc: 'JPABC260571',
        spotify_id: 'spotify-admin-audio-feature-advanced-filter-match',
        duration_ms: 420_000,
        loudness: -5.0,
        time_signature: 5,
        analysis_url: ''
      )
      other_feature = create_spotify_track_audio_feature(
        jan_code: '9777777777972',
        isrc: 'JPABC260572',
        spotify_id: 'spotify-admin-audio-feature-advanced-filter-other',
        duration_ms: 90_000,
        loudness: -25.0,
        time_signature: 4,
        analysis_url: 'https://api.spotify.com/v1/audio-analysis/other'
      )

      get admin_resources_url('spotify_track_audio_features'), params: {
        filters: {
          audio_loudness: 'loud',
          audio_duration: 'long',
          audio_time_signature: 'irregular',
          audio_data_quality: 'missing_analysis_url'
        }
      }

      assert_response :success
      assert_select '.admin-filter-field label', text: '音量'
      assert_select '.admin-filter-field label', text: '長さ'
      assert_select '.admin-filter-field label', text: '拍子'
      assert_select '.admin-filter-field label', text: 'データ品質'
      assert_select 'select[name=?] option[selected]', 'filters[audio_loudness]', text: '大きめ（-8 dB以上）'
      assert_select 'select[name=?] option[selected]', 'filters[audio_duration]', text: '長い（6分以上）'
      assert_select 'select[name=?] option[selected]', 'filters[audio_time_signature]', text: '変拍子（5拍子以上）'
      assert_select 'select[name=?] option[selected]', 'filters[audio_data_quality]', text: '解析URLなし'
      assert_select 'td', text: matching_feature.spotify_id
      assert_select 'td', { text: other_feature.spotify_id, count: 0 }
    end

    test 'filters records separately from keyword search' do
      missing_album = Album.create!(jan_code: '9777777777781')
      delivered_album = Album.create!(jan_code: '9777777777782')
      AppleMusicAlbum.create!(
        album: delivered_album,
        apple_music_id: 'apple-music-delivered-admin',
        name: 'Delivered Admin Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      get admin_resources_url('albums'), params: { q: '977777777778', filters: { not_delivered: 'apple_music' } }

      assert_response :success
      assert_select 'input[name=?][value=?]', 'q', '977777777778'
      assert_select 'select[name=?]', 'filters[not_delivered]'
      assert_select 'td', text: missing_album.jan_code
      assert_select 'td', { text: delivered_album.jan_code, count: 0 }
    end

    test 'matches spotify album display filter' do
      active_album = Album.create!(jan_code: '9777777777811', is_touhou: true)
      inactive_album = Album.create!(jan_code: '9777777777812')
      non_touhou_album = Album.create!(jan_code: '9777777777813', is_touhou: false)
      active_spotify_album = SpotifyAlbum.create!(
        album: active_album,
        spotify_id: 'spotify-admin-display-active',
        album_type: 'album',
        name: 'Active Display Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        payload: {}
      )
      inactive_spotify_album = SpotifyAlbum.create!(
        album: inactive_album,
        spotify_id: 'spotify-admin-display-inactive',
        album_type: 'album',
        name: 'Inactive Display Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: false,
        payload: {}
      )
      non_touhou_spotify_album = SpotifyAlbum.create!(
        album: non_touhou_album,
        spotify_id: 'spotify-admin-display-non-touhou',
        album_type: 'album',
        name: 'Non Touhou Display Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        payload: {}
      )

      get admin_resources_url('spotify_albums')

      assert_response :success
      assert_select '.admin-filter-field label', text: '表示'
      assert_select '.admin-filter-field label', text: '東方'
      assert_select 'select[name=?][onchange=?]', 'filters[display]', 'this.form.requestSubmit()'
      assert_select 'select[name=?][onchange=?]', 'filters[touhou]', 'this.form.requestSubmit()'
      assert_select 'select[name=?] option[selected]', 'filters[display]', text: 'アクティブのみ'
      assert_select 'td', text: active_spotify_album.name
      assert_select 'td', text: non_touhou_spotify_album.name
      assert_select 'td', { text: inactive_spotify_album.name, count: 0 }

      get admin_resources_url('spotify_albums'), params: { filters: { display: 'inactive' } }

      assert_response :success
      assert_select 'td', text: inactive_spotify_album.name
      assert_select 'td', { text: active_spotify_album.name, count: 0 }

      get admin_resources_url('spotify_albums'), params: { filters: { display: 'active', touhou: 'true' } }

      assert_response :success
      assert_select 'td', text: active_spotify_album.name
      assert_select 'td', { text: non_touhou_spotify_album.name, count: 0 }
    end

    test 'shows streaming album track status with quick action' do
      album = Album.create!(jan_code: '9777777777831')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-track-status',
        album_type: 'album',
        name: 'Track Status Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        total_tracks: 2,
        payload: {}
      )
      track = Track.create!(album:, isrc: 'JPABC260301')
      SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id: 'spotify-admin-track-status-track',
        name: 'Track Status Song',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('spotify_albums'), params: { q: spotify_album.spotify_id }

      assert_response :success
      assert_select 'th', text: '楽曲取得'
      assert_select '.admin-track-status-count', text: '1 / 2'
      assert_select '.admin-track-status .badge', text: '不足'
      assert_select 'a[href=?].admin-track-status-action', admin_resource_action_path('spotify_albums', 'fetch_spotify_album'), text: '取得へ'
    end

    test 'filters streaming albums by track status' do
      incomplete_album = Album.create!(jan_code: '9777777777841')
      complete_album = Album.create!(jan_code: '9777777777842')
      missing_album = Album.create!(jan_code: '9777777777843')
      incomplete_spotify_album = SpotifyAlbum.create!(
        album: incomplete_album,
        spotify_id: 'spotify-admin-track-status-incomplete',
        album_type: 'album',
        name: 'Incomplete Track Status Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        total_tracks: 2,
        payload: {}
      )
      complete_spotify_album = SpotifyAlbum.create!(
        album: complete_album,
        spotify_id: 'spotify-admin-track-status-complete',
        album_type: 'album',
        name: 'Complete Track Status Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        total_tracks: 1,
        payload: {}
      )
      missing_spotify_album = SpotifyAlbum.create!(
        album: missing_album,
        spotify_id: 'spotify-admin-track-status-missing',
        album_type: 'album',
        name: 'Missing Track Status Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        total_tracks: 1,
        payload: {}
      )
      incomplete_track = Track.create!(album: incomplete_album, isrc: 'JPABC260401')
      complete_track = Track.create!(album: complete_album, isrc: 'JPABC260402')
      SpotifyTrack.create!(
        album: incomplete_album,
        track: incomplete_track,
        spotify_album: incomplete_spotify_album,
        spotify_id: 'spotify-admin-track-status-incomplete-track',
        name: 'Incomplete Track Status Song',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )
      SpotifyTrack.create!(
        album: complete_album,
        track: complete_track,
        spotify_album: complete_spotify_album,
        spotify_id: 'spotify-admin-track-status-complete-track',
        name: 'Complete Track Status Song',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('spotify_albums'), params: { filters: { display: 'active', track_status: 'incomplete' } }

      assert_response :success
      assert_select '.admin-filter-field label', text: '楽曲取得'
      assert_select 'select[name=?][onchange=?]', 'filters[track_status]', 'this.form.requestSubmit()'
      assert_select 'td', text: incomplete_spotify_album.name
      assert_select 'td', { text: complete_spotify_album.name, count: 0 }
      assert_select 'td', { text: missing_spotify_album.name, count: 0 }
    end

    test 'shows readable admin pagination' do
      (Admin::Resource::DEFAULT_ITEMS + 1).times do |index|
        Circle.create!(name: "Pagination Circle #{index}")
      end

      get admin_resources_url('circles'), params: { scroll: 'pagination' }

      assert_response :success
      assert_select '.admin-view-mode-label', text: '表示方式'
      assert_select 'a.admin-view-mode-link.is-active', text: 'ページ送り'
      assert_select 'a.admin-view-mode-link[href$=?]', admin_resources_path('circles'), text: '無限スクロール'
      assert_select 'nav.admin-pagination[aria-label=?]', 'ページ送り'
      assert_select '.admin-pagination-summary', /件中/
      assert_select '.admin-pagination-link.is-current', text: '1'
      assert_select 'a.admin-pagination-link[aria-label=?]', '2ページへ移動'
    end

    test 'supports infinite scroll mode on admin index' do
      (Admin::Resource::DEFAULT_ITEMS + 1).times do |index|
        Circle.create!(name: "Infinite Scroll Circle #{index}")
      end

      get admin_resources_url('circles')

      assert_response :success
      assert_select 'input[type=hidden][name=?][value=?]', 'scroll', 'infinite'
      assert_select 'a.admin-view-mode-link.is-active', text: '無限スクロール'
      assert_select '.admin-table-panel[data-controller=?]', 'admin-infinite-scroll'
      assert_select '.admin-table-panel[data-admin-infinite-scroll-next-url-value*=?]', 'scroll=infinite'
      assert_select '.admin-table-panel[data-admin-infinite-scroll-next-url-value*=?]', 'page=2'
      assert_select '.admin-infinite-scroll-status', text: '下までスクロールすると追加で読み込みます。'
      assert_select '.admin-infinite-scroll-sentinel'
      assert_select 'nav.admin-pagination', 0
    end

    test 'filters streaming tracks by touhou flag' do
      touhou_album = Album.create!(jan_code: '9777777777821', is_touhou: true)
      non_touhou_album = Album.create!(jan_code: '9777777777822', is_touhou: false)
      touhou_track = Track.create!(album: touhou_album, isrc: 'JPABC260201', is_touhou: true)
      non_touhou_track = Track.create!(album: non_touhou_album, isrc: 'JPABC260202', is_touhou: false)
      touhou_spotify_album = SpotifyAlbum.create!(
        album: touhou_album,
        spotify_id: 'spotify-admin-track-filter-album-touhou',
        album_type: 'album',
        name: 'Touhou Track Filter Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      non_touhou_spotify_album = SpotifyAlbum.create!(
        album: non_touhou_album,
        spotify_id: 'spotify-admin-track-filter-album-non-touhou',
        album_type: 'album',
        name: 'Non Touhou Track Filter Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      touhou_spotify_track = SpotifyTrack.create!(
        album: touhou_album,
        track: touhou_track,
        spotify_album: touhou_spotify_album,
        spotify_id: 'spotify-admin-track-filter-touhou',
        name: 'Touhou Filter Track',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )
      non_touhou_spotify_track = SpotifyTrack.create!(
        album: non_touhou_album,
        track: non_touhou_track,
        spotify_album: non_touhou_spotify_album,
        spotify_id: 'spotify-admin-track-filter-non-touhou',
        name: 'Non Touhou Filter Track',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        payload: {}
      )

      get admin_resources_url('spotify_tracks'), params: { filters: { touhou: 'true' } }

      assert_response :success
      assert_select '.admin-filter-field label', text: '東方'
      assert_select 'select[name=?]', 'filters[touhou]'
      assert_select 'td', text: touhou_spotify_track.name
      assert_select 'td', { text: non_touhou_spotify_track.name, count: 0 }
    end

    test 'creates updates and destroys a circle' do
      assert_difference('Circle.count', 1) do
        post admin_resources_url('circles'), params: { record: { name: 'New Admin Circle' } }
      end

      circle = Circle.find_by!(name: 'New Admin Circle')

      assert_redirected_to admin_resource_path('circles', circle)

      patch admin_resource_url('circles', circle), params: { record: { name: 'Updated Admin Circle' } }

      assert_redirected_to admin_resource_path('circles', circle)
      follow_redirect!

      assert_response :success
      assert_select '.admin-toast-item.alert-success[role=?]', 'status', text: /サークルを更新しました。/
      assert_equal 'Updated Admin Circle', circle.reload.name

      assert_difference('Circle.count', -1) do
        delete admin_resource_url('circles', circle)
      end
      assert_redirected_to admin_resources_path('circles')
    end

    test 'rejects invalid json payload' do
      album = Album.create!(jan_code: '9999999999999')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-test',
        album_type: 'album',
        name: 'Admin Test Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )

      patch admin_resource_url('spotify_albums', spotify_album), params: { record: { payload: '{invalid' } }

      assert_response :unprocessable_content
      assert_select '.alert-error', /JSON/
    end

    test 'associates validation errors with invalid form fields' do
      post admin_resources_url('spotify_playlists'), params: {
        record: {
          spotify_id: '',
          spotify_user_id: '',
          name: ''
        }
      }

      assert_response :unprocessable_content
      assert_select '.alert-error', count: 1
      assert_select '#admin-form-error-summary[role=?][aria-labelledby=?][tabindex=?]', 'alert', 'admin-form-error-title', '-1'
      assert_select 'input#spotify_playlists_spotify_id[aria-invalid=?][aria-describedby=?]',
                    'true', 'spotify_playlists_spotify_id_error'
      assert_select 'ul#spotify_playlists_spotify_id_error li', text: /Spotify/
      assert_select 'input#spotify_playlists_spotify_user_id[aria-invalid=?][aria-describedby=?]',
                    'true', 'spotify_playlists_spotify_user_id_error'
      assert_select 'ul#spotify_playlists_spotify_user_id_error li', text: /Spotify user/
      assert_select 'input#spotify_playlists_name[aria-invalid=?][aria-describedby=?]',
                    'true', 'spotify_playlists_name_error'
      assert_select 'ul#spotify_playlists_name_error li', text: /Name/
    end

    test 'formats payload as pretty json on detail page' do
      album = Album.create!(jan_code: '9888888888899')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'spotify-admin-json',
        album_type: 'album',
        name: 'Admin JSON Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: { 'images' => [{ 'url' => 'https://example.test/json-cover.jpg' }] }
      )

      get admin_resource_url('spotify_albums', spotify_album)

      assert_response :success
      assert_select 'pre.admin-json-block', /"images": \[/
      assert_select 'pre.admin-json-block', %r{"url": "https://example.test/json-cover.jpg"}
    end

    test 'does not mount legacy avo admin' do
      get '/avo'

      assert_response :not_found
    end

    test 'does not route unknown admin resource names to generic resources controller' do
      get '/admin/import-legacy'

      assert_response :not_found
    end

    test 'shows action confirmation without running the action' do
      get admin_resource_action_url('albums', 'change_touhou_flag')

      assert_response :success
      assert_select 'h1', '東方フラグを変更'
      assert_select '.alert-warning', /外部API通信/
      assert_select '.admin-action-execution-panel .admin-panel-header h2', text: '実行内容'
      assert_select '.admin-action-summary strong', '東方フラグを変更'
      assert_select '.admin-action-summary p', /原曲紐づけ済み/
      assert_select '.admin-action-checklist li', /進捗を確認できます/
      assert_select '.admin-action-checklist li', /未検出/
      assert_select '.admin-action-layout'
      assert_select '.admin-action-side-panel'
      assert_select 'form[data-controller=?][data-action=?]', 'admin-action-confirm', 'submit->admin-action-confirm#submit'
      assert_select '.modal[data-admin-action-confirm-target=?]', 'modal'
      assert_select '#admin-action-confirm-title', text: 'アクションを実行しますか？'
      assert_select '.admin-action-confirm-description', /原曲紐づけ済み/
      assert_select 'button[type=submit]', text: '実行'
      assert_select 'button[type=submit][data-turbo-confirm]', count: 0
    end

    test 'shows the target count before fetching missing Spotify audio features' do
      album = Album.create!(jan_code: '4990000000201')
      track = Track.create!(album:, isrc: 'JPADMINAUDIO0201')
      spotify_album = SpotifyAlbum.create!(
        album:,
        spotify_id: 'admin-audio-target-album',
        album_type: 'album',
        name: 'Admin Audio Target Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id: 'admin-audio-target-track',
        name: 'Admin Audio Target Track',
        label: Album::TOUHOU_MUSIC_LABEL
      )

      get admin_resource_action_url('spotify_track_audio_features', 'fetch_missing_spotify_audio_features')

      assert_response :success
      assert_select 'h1', 'Spotify未取得オーディオ特性だけ取得'
      assert_select '.admin-action-target-summary strong', '1曲'
      assert_select '.admin-action-target-summary p', /未取得の楽曲だけ/
      assert_select 'button[type=submit]', text: '1曲のオーディオ特性を取得'
      assert_select '.admin-action-side-panel .alert-warning', /未取得の1曲を取得/
    end

    test 'does not enqueue the missing Spotify audio feature action when there are no targets' do
      get admin_resource_action_url('spotify_track_audio_features', 'fetch_missing_spotify_audio_features')

      assert_response :success
      assert_select '.admin-action-target-summary strong', '0曲'
      assert_select 'button[type=submit][disabled]', text: '0曲のオーディオ特性を取得'
      assert_select '.admin-action-side-panel .alert-warning', text: I18n.t('admin.actions.fetch_missing_spotify_audio_features.no_targets')

      assert_no_enqueued_jobs do
        post admin_resource_action_url('spotify_track_audio_features', 'fetch_missing_spotify_audio_features')
      end

      assert_redirected_to admin_resource_action_path('spotify_track_audio_features', 'fetch_missing_spotify_audio_features')
      assert_equal I18n.t('admin.actions.fetch_missing_spotify_audio_features.no_targets'), flash[:alert]
    end

    test 'shows target counts for missing streaming track actions' do
      album = Album.create!(jan_code: '4990000000301')
      Track.create!(album:, isrc: 'JPADMINMISSING0301')
      SpotifyAlbum.create!(
        album:,
        active: true,
        spotify_id: 'admin-missing-streaming-album',
        album_type: 'album',
        name: 'Admin Missing Streaming Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      AppleMusicAlbum.create!(
        album:,
        apple_music_id: 'admin-missing-streaming-apple-album',
        name: 'Admin Missing Streaming Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-missing-streaming-line-album',
        name: 'Admin Missing Streaming LINE Album',
        total_tracks: 1
      )
      YtmusicAlbum.create!(
        album:,
        browse_id: 'admin-missing-streaming-ytmusic-album',
        name: 'Admin Missing Streaming YouTube Album',
        total_tracks: 1
      )

      missing_action_preview_specs.each do |resource_key, action_key, count_text, run_label|
        get admin_resource_action_url(resource_key, action_key)

        assert_response :success
        assert_select '.admin-action-target-summary strong', count_text
        assert_select '.admin-action-target-summary p', /だけを対象/
        assert_select 'button[type=submit]', text: run_label
        assert_select '.admin-action-side-panel .alert-warning', /#{Regexp.escape(count_text)}/
      end
    end

    test 'does not enqueue missing streaming track actions when there are no targets' do
      missing_action_preview_specs.each do |resource_key, action_key, count_text, run_label|
        get admin_resource_action_url(resource_key, action_key)

        assert_response :success
        assert_select '.admin-action-target-summary strong', count_text.sub('1', '0')
        assert_select 'button[type=submit][disabled]', text: run_label.sub('1', '0')
        assert_select '.admin-action-side-panel .alert-warning', text: I18n.t("admin.actions.#{action_key}.no_targets")

        assert_no_enqueued_jobs do
          post admin_resource_action_url(resource_key, action_key)
        end

        assert_redirected_to admin_resource_action_path(resource_key, action_key)
        assert_equal I18n.t("admin.actions.#{action_key}.no_targets"), flash[:alert]
      end
    end

    test 'shows ytmusic jan action form without browser confirm dependency' do
      get admin_resource_action_url('ytmusic_albums', 'process_ytmusic_jan_to_album_browse_ids')

      assert_response :success
      assert_select 'h1', 'JAN_TO_ALBUM_BROWSE_IDS を処理'
      assert_select 'form[action=?][method=post]', admin_resource_action_path('ytmusic_albums', 'process_ytmusic_jan_to_album_browse_ids')
      assert_select 'form[data-controller=?][data-action=?]', 'admin-action-confirm', 'submit->admin-action-confirm#submit'
      assert_select '.alert-warning', /外部API通信/
      assert_select '.modal[data-admin-action-confirm-target=?]', 'modal'
      assert_select 'button[type=submit]', text: '実行'
      assert_select 'button[type=submit][data-turbo-confirm]', count: 0
    end

    test 'allows an album to override the display title service' do
      album = Album.create!(jan_code: '9777777777999')

      get admin_edit_resource_url('albums', album)

      assert_response :success
      assert_select 'select[name=?]', 'record[title_source_override]'
      assert_select 'select[name=?] option[value=?]', 'record[title_source_override]', 'apple_music', text: 'Apple Music'
      assert_select '#albums_title_source_override_help', text: /アルバム単位/

      patch admin_resource_url('albums', album), params: { record: { title_source_override: 'apple_music' } }

      assert_redirected_to admin_resource_path('albums', album)
      assert_equal 'apple_music', album.reload.title_source_override
      follow_redirect!

      assert_select '.admin-detail-table th', text: '表示名の配信元（手動指定）'
      assert_select '.admin-detail-table td .admin-title-source-override', text: 'Apple Music'
    end

    private

    def missing_action_preview_specs
      [
        ['spotify_tracks', 'fetch_missing_spotify_tracks', '1アルバム', '1アルバムの楽曲を取得'],
        ['apple_music_tracks', 'fetch_missing_apple_music_tracks', '1曲', '1曲のApple Music楽曲を取得'],
        ['line_music_tracks', 'fetch_missing_line_music_tracks', '1アルバム', '1アルバムの楽曲を取得'],
        ['ytmusic_tracks', 'fetch_missing_ytmusic_tracks', '1アルバム', '1アルバムの楽曲を取得']
      ]
    end

    def create_spotify_track_audio_feature(
      jan_code:,
      isrc:,
      spotify_id:,
      **overrides
    )
      attributes = spotify_track_audio_feature_attributes(overrides)
      album = Album.find_or_create_by!(jan_code:)
      track = Track.create!(album:, isrc:)
      spotify_album = SpotifyAlbum.find_by(album:) || SpotifyAlbum.create!(
        album:,
        spotify_id: "spotify-admin-audio-feature-album-#{jan_code}",
        album_type: 'album',
        name: attributes.fetch(:spotify_album_name),
        label: Album::TOUHOU_MUSIC_LABEL,
        payload: {}
      )
      spotify_track = SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id:,
        name: attributes.fetch(:spotify_track_name),
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: attributes.fetch(:disc_number),
        track_number: attributes.fetch(:track_number),
        duration_ms: attributes.fetch(:duration_ms),
        payload: {}
      )
      SpotifyTrackAudioFeature.create!(
        track:,
        spotify_track:,
        spotify_id:,
        acousticness: 0.1,
        danceability: 0.6,
        duration_ms: attributes.fetch(:duration_ms),
        energy: attributes.fetch(:energy),
        instrumentalness: 0.1,
        key: 1,
        liveness: 0.1,
        loudness: attributes.fetch(:loudness),
        mode: attributes.fetch(:mode),
        speechiness: 0.1,
        tempo: attributes.fetch(:tempo),
        time_signature: attributes.fetch(:time_signature),
        valence: 0.5,
        analysis_url: attributes.fetch(:analysis_url),
        payload: attributes.fetch(:payload)
      )
    end

    def assert_streaming_album_external_link(resource_key, record, label, url)
      get admin_resource_url(resource_key, record)

      assert_response :success
      assert_select '.admin-external-link-bar', text: /外部リンク/
      assert_select '.admin-external-link-bar a[href=?][target=?][rel=?]', url, '_blank', 'noopener noreferrer', text: label
    end

    def spotify_track_audio_feature_attributes(overrides)
      {
        spotify_album_name: 'Admin Audio Feature Album',
        spotify_track_name: 'Admin Audio Feature Track',
        disc_number: 1,
        track_number: 1,
        duration_ms: 180_000,
        tempo: 128.0,
        energy: 0.5,
        mode: 1,
        loudness: -5.0,
        time_signature: 4,
        analysis_url: '',
        payload: {}
      }.merge(overrides)
    end
  end
end
