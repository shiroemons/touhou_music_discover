# frozen_string_literal: true

require 'test_helper'

module Admin
  class OriginalSongAssignmentsControllerTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'shows albums with missing tracks by default' do
      missing_track = create_track(jan_code: '9777777779101', isrc: 'JPABC269101')
      linked_track = create_track(jan_code: '9777777779102', isrc: 'JPABC269102')
      linked_track.original_songs << create_original_song(code: 'ASSIGN-DEFAULT-001', title: 'Assigned Default Song')

      get admin_track_original_song_assignments_url

      assert_response :success
      assert_select 'h1', '原曲付け'
      assert_select 'nav.adm-nav a[aria-current=page][href=?]', admin_track_original_song_assignments_path,
                    text: /原曲付け/
      assert_select '.adm-menu a[href=?] b', admin_resource_action_path('tracks', 'auto_assign_original_songs'),
                    text: '原曲を自動で付ける'
      assert_select '.adm-menu a[href=?]', admin_resource_action_path('tracks', 'export_missing_original_songs_tracks')
      assert_select '.adm-menu a[href=?]', admin_resource_action_path('tracks', 'import_tracks_with_original_songs')
      assert_select '.adm-page-head', text: /1枚・未設定 1曲/
      assert_select 'form[role=search] a[aria-current=page]', text: 'アルバム表示'
      assert_select 'a', { text: 'ページ送り', count: 0 }
      assert_select '.admin-original-song-assignment-panel[data-controller~=?]', 'admin-infinite-scroll'
      assert_select 'form[role=search] select[name=?] option[selected]', 'status', text: '原曲未設定'
      assert_select 'input[name=?][type=?]', 'show_identifiers', 'checkbox', count: 1
      assert_select 'table.admin-original-song-assignment-table th', { text: 'JANコード', count: 0 }
      assert_select 'table.admin-original-song-assignment-table th', { text: 'ISRC', count: 0 }
      assert_select 'table.admin-original-song-album-table'
      album_headers = css_select('table.admin-original-song-album-table thead th').map { |header| header.text.strip }

      assert_equal %w[JANコード サークル アルバム 未設定楽曲数], album_headers
      assert_select 'table.admin-original-song-album-table thead th[scope=?]', 'col', count: 4
      assert_select 'summary.admin-original-song-album-summary span[data-label]', count: 4
      assert_select 'details[data-controller=?]', 'admin-original-song-album', count: 1
      assert_select 'td', { text: missing_track.isrc, count: 0 }
      assert_select 'form[method=?]', 'post'
      assert_select 'input[name=?]', "assignments[#{missing_track.id}][original_song_codes]", count: 0
      assert_select 'input[name=?]', "assignments[#{linked_track.id}][original_song_codes]", count: 0
    end

    test 'distinguishes an empty assignment target from filtered no matches' do
      get admin_track_original_song_assignments_url, params: { q: 'no-assignment-match', view: 'tracks' }

      assert_response :success
      assert_select '.admin-table-empty-state strong', '条件に一致する対象楽曲がありません。'
      assert_select '.admin-table-empty-state p', text: /検索語や対象を変更するか/
      assert_select '.admin-table-empty-state a[href=?]',
                    admin_track_original_song_assignments_path(view: 'tracks'),
                    text: '解除'

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      assert_select '.admin-table-empty-state strong', '対象の楽曲はありません。'
      assert_select '.admin-table-empty-state p', '原曲未設定の楽曲はありません。'
      assert_select '.admin-table-empty-state a', count: 0
    end

    test 'loads only the missing tracks when an album is expanded' do
      album = Album.create!(jan_code: '9777777779103')
      missing_track = Track.create!(album:, isrc: 'JPABC269103')
      linked_track = Track.create!(album:, isrc: 'JPABC269104')
      linked_track.original_songs << create_original_song(code: 'ASSIGN-ALBUM-001', title: 'Assigned Album Song')

      get admin_track_original_song_assignment_album_url(album.jan_code)

      assert_response :success
      assert_select 'table.admin-original-song-album-track-table-inner'
      assert_select 'input[name=?]', "assignments[#{missing_track.id}][original_song_codes]"
      assert_select 'input[name=?]', "assignments[#{linked_track.id}][original_song_codes]", count: 0
      assert_select 'td.admin-original-song-search-cell', count: 1
      assert_select 'input.admin-original-song-search-input[role=?][aria-label=?][aria-controls=?]',
                    'combobox', '原曲検索', "admin-original-song-options-#{missing_track.id}"
      assert_select "#admin-original-song-options-#{missing_track.id}[role=?]", 'listbox'
    end

    test 'does not expose the album track endpoint for non-missing status' do
      album = Album.create!(jan_code: '9777777779104')
      track = Track.create!(album:, isrc: 'JPABC269105')
      track.original_songs << create_original_song(code: 'ASSIGN-ALBUM-002', title: 'Already Assigned Album Song')

      get admin_track_original_song_assignment_album_url(album.jan_code), params: { status: 'present' }

      assert_response :not_found
    end

    test 'supports pagination and infinite scroll display modes' do
      (Admin::Resource::DEFAULT_ITEMS + 1).times do |index|
        create_track(jan_code: format('977777777%04d', index), isrc: format('JPABC%07d', index))
      end

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      assert_select '.admin-original-song-assignment-panel[data-controller~=?]', 'admin-infinite-scroll'
      assert_select '.admin-original-song-assignment-panel[data-admin-infinite-scroll-next-url-value*=?]', 'scroll=infinite'
      assert_select '.admin-original-song-assignment-panel[data-admin-infinite-scroll-next-url-value*=?]', 'page=2'
      assert_select 'tbody[data-admin-infinite-scroll-target=?]', 'rows'
      assert_select '.admin-infinite-scroll-status', text: '下までスクロールすると追加で読み込みます。'
      assert_select '.admin-infinite-scroll-sentinel'
      assert_select 'nav.adm-pagination', 0

      get admin_track_original_song_assignments_url, params: { scroll: 'pagination', view: 'tracks' }

      assert_response :success
      assert_select 'form[role=search] input[type=hidden][name=?][value=?]', 'scroll', 'pagination'
      assert_select 'nav.adm-pagination[aria-label=?]', 'ページ送り'
      assert_select '.admin-original-song-assignment-panel[data-controller~=?]', 'admin-infinite-scroll', count: 0
      assert_select '.admin-infinite-scroll-status', 0
    end

    test 'shows the streaming track number between album and name' do
      track = create_track(jan_code: '9777777779141', isrc: 'JPABC269141')
      spotify_album = create_spotify_album(album: track.album, spotify_id: 'assign-display-album')
      create_spotify_track(album: track.album, track:, spotify_album:, spotify_id: 'assign-display-track', track_number: 7)

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      headers = css_select('thead tr th').map { |header| header.text.strip }

      assert_equal %w[サークル アルバム名 曲番 名前 原曲], headers
      assert_select 'table.admin-original-song-assignment-table thead th[scope=?]', 'col', count: 5
      assert_select 'tbody tr td:nth-child(3)', text: '7'
      assert_select 'tr[data-controller=?][data-admin-original-song-picker-error-text-value=?]',
                    'admin-original-song-picker', '候補の読み込みに失敗しました。'
      assert_select '[data-admin-original-song-picker-target=?][role=?][aria-live=?]', 'listbox', 'listbox', 'polite'
      assert_select '.admin-original-song-paste-hint',
                    text: '複数行は区切り文字があれば曲ごとに配布。区切り文字なしは現在の曲へ。Shift貼り付けで1行ずつ配布。Ctrl/Cmd+Zで戻し、Ctrl/Cmd+Shift+Zでやり直せます。'
    end

    test 'renders album and track names as copy buttons' do
      track = create_track(jan_code: '9777777779142', isrc: 'JPABC269142')
      spotify_album = create_spotify_album(album: track.album, spotify_id: 'assign-copy-album')
      create_spotify_track(album: track.album, track:, spotify_album:, spotify_id: 'assign-copy-track', track_number: 1)

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      assert_select 'form.admin-original-song-assignment-form[data-controller~=?]', 'admin-clipboard'
      assert_select '.admin-toast-container[data-controller=?]', 'admin-toast'
      assert_select '.admin-copy-status', count: 0
      assert_select 'td:nth-child(2) button.admin-copyable-value[type=?][data-action=?][data-admin-clipboard-text-value=?]',
                    'button', 'admin-clipboard#copy', 'assign-copy-album', text: 'assign-copy-album'
      assert_select 'td:nth-child(4) button.admin-copyable-value[type=?][data-action=?][data-admin-clipboard-text-value=?]',
                    'button', 'admin-clipboard#copy', 'assign-copy-track', text: 'assign-copy-track'
    end

    test 'renders album names as copy buttons in album view' do
      track = create_track(jan_code: '9777777779144', isrc: 'JPABC269144')
      create_spotify_album(album: track.album, spotify_id: 'assign-copy-group-album')

      get admin_track_original_song_assignments_url

      assert_response :success
      assert_select 'summary.admin-original-song-album-summary .admin-copyable-value[type=?][data-action=?][data-admin-clipboard-text-value=?]',
                    'button', 'admin-clipboard#copy', 'assign-copy-group-album', text: 'assign-copy-group-album'
    end

    test 'uses the album-level Japanese title source in copy buttons' do
      track = create_track(jan_code: '9777777779145', isrc: 'JPABC269145')
      spotify_album = create_spotify_album(album: track.album, spotify_id: 'assign-source-spotify-album')
      create_spotify_track(album: track.album, track:, spotify_album:, spotify_id: 'assign-source-spotify-track', track_number: 1)
      apple_album = AppleMusicAlbum.create!(
        album: track.album,
        apple_music_id: 'assign-source-apple-album',
        name: '日本語アルバム',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1,
        payload: {}
      )
      AppleMusicTrack.create!(
        album: track.album,
        track:,
        apple_music_album: apple_album,
        apple_music_id: 'assign-source-apple-track',
        artist_name: '',
        composer_name: '',
        name: '日本語曲',
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number: 1,
        payload: {}
      )

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      assert_select 'td.admin-original-song-assignment-album-cell button[data-admin-clipboard-text-value=?]', '日本語アルバム'
      assert_select 'td.admin-original-song-assignment-track-name-cell button[data-admin-clipboard-text-value=?]', '日本語曲'
    end

    test 'shows the album thumbnail without adding it to the track name' do
      track = create_track(jan_code: '9777777779143', isrc: 'JPABC269143')
      spotify_album = create_spotify_album(
        album: track.album,
        spotify_id: 'assign-thumbnail-album',
        image_url: 'https://example.test/assign-thumbnail.jpg'
      )
      create_spotify_track(album: track.album, track:, spotify_album:, spotify_id: 'assign-thumbnail-track', track_number: 1)

      get admin_track_original_song_assignments_url, params: { view: 'tracks' }

      assert_response :success
      assert_select 'td.admin-original-song-assignment-album-cell img[src=?]', 'https://example.test/assign-thumbnail.jpg', count: 1
      assert_select 'td.admin-original-song-assignment-track-name-cell img', count: 0
    end

    test 'can show tracks that already have original songs' do
      missing_track = create_track(jan_code: '9777777779111', isrc: 'JPABC269111')
      linked_track = create_track(jan_code: '9777777779112', isrc: 'JPABC269112')
      linked_track.original_songs << create_original_song(code: 'ASSIGN-PRESENT-001', title: 'Assigned Present Song')

      get admin_track_original_song_assignments_url, params: { status: 'present', view: 'tracks' }

      assert_response :success
      assert_select 'input[name=?]', "assignments[#{linked_track.id}][original_song_codes]"
      assert_select 'input[name=?]', "assignments[#{missing_track.id}][original_song_codes]", count: 0
    end

    test 'can show track identifiers when requested' do
      track = create_track(jan_code: '9777777779113', isrc: 'JPABC269113')

      get admin_track_original_song_assignments_url, params: { show_identifiers: '1', view: 'tracks' }

      assert_response :success
      assert_select 'input[name=?][type=?][checked=?]', 'show_identifiers', 'checkbox', 'checked'
      assert_select 'th', text: 'JANコード'
      assert_select 'th', text: 'ISRC'
      assert_select 'td', text: track.jan_code
      assert_select 'td', text: track.isrc
    end

    test 'orders tracks by streaming track number within the same album' do
      album = Album.create!(jan_code: '9777777779115')
      spotify_album = create_spotify_album(album:, spotify_id: 'assign-order-album')
      second_track = Track.create!(album:, isrc: 'JPABC2691152')
      first_track = Track.create!(album:, isrc: 'JPABC2691151')
      create_spotify_track(album:, track: second_track, spotify_album:, spotify_id: 'assign-order-track-2', track_number: 2)
      create_spotify_track(album:, track: first_track, spotify_album:, spotify_id: 'assign-order-track-1', track_number: 1)

      get admin_track_original_song_assignments_url, params: { q: album.jan_code, view: 'tracks' }

      assert_response :success
      assert_operator response.body.index('assign-order-track-1'), :<, response.body.index('assign-order-track-2')
    end

    test 'updates original song assignments with multiple selected songs' do
      track = create_track(jan_code: '9777777779121', isrc: 'JPABC269121')
      first_song = create_original_song(code: 'ASSIGN-UPDATE-001', title: 'Assigned Update First', track_number: 1)
      second_song = create_original_song(code: 'ASSIGN-UPDATE-002', title: 'Assigned Update Second', track_number: 2)

      patch admin_track_original_song_assignments_url,
            params: {
              view: 'tracks',
              scroll: 'pagination',
              assignments: {
                track.id => {
                  original_song_codes: "#{first_song.code},#{second_song.code}"
                }
              }
            }

      assert_redirected_to admin_track_original_song_assignments_path(view: 'tracks', scroll: 'pagination')
      assert_equal [first_song.code, second_song.code], track.reload.original_songs.order(:track_number).pluck(:code)
    end

    test 'does not persist partial updates when an original song code is invalid' do
      valid_track = create_track(jan_code: '9777777779131', isrc: 'JPABC269131')
      invalid_track = create_track(jan_code: '9777777779132', isrc: 'JPABC269132')
      song = create_original_song(code: 'ASSIGN-ROLLBACK-001', title: 'Assigned Rollback Song')

      patch admin_track_original_song_assignments_url,
            params: {
              assignments: {
                valid_track.id => { original_song_codes: song.code },
                invalid_track.id => { original_song_codes: 'ASSIGN-MISSING-999' }
              }
            }

      assert_redirected_to admin_track_original_song_assignments_path
      assert_empty valid_track.reload.original_songs
      assert_empty invalid_track.reload.original_songs
    end

    test 'applies only what was changed on the screen to songs assigned elsewhere meanwhile' do
      kept, removed, added, elsewhere = %w[KEPT REMOVED ADDED ELSEWHERE].map { create_original_song(code: "ASSIGN-#{it}", title: it) }
      changed_track = create_track(jan_code: '9777777779141', isrc: 'JPABC269141')
      untouched_track = create_track(jan_code: '9777777779142', isrc: 'JPABC269142')
      changed_track.original_songs << [kept, removed, elsewhere]
      untouched_track.original_songs << elsewhere

      patch admin_track_original_song_assignments_url,
            params: {
              assignments: {
                changed_track.id => { loaded_codes: [kept, removed].map(&:code).join(','), original_song_codes: [kept, added].map(&:code).join(',') },
                untouched_track.id => { loaded_codes: '', original_song_codes: '' }
              }
            }

      assert_equal [kept, added, elsewhere].map(&:code).sort, changed_track.reload.original_songs.map(&:code).sort
      assert_equal [elsewhere], untouched_track.reload.original_songs
    end

    test 'removes every original song only when the field is sent empty' do
      track = create_track(jan_code: '9777777779151', isrc: 'JPABC269151')
      song = create_original_song(code: 'ASSIGN-EMPTY-001', title: 'Assigned Empty Song')
      track.original_songs << song

      [{ loaded_codes: song.code }, 'broken'].each do |assignment|
        patch admin_track_original_song_assignments_url, params: { assignments: { track.id => assignment } }

        assert_redirected_to admin_track_original_song_assignments_path
        assert_predicate flash[:alert], :present?
        assert_equal [song], track.reload.original_songs
      end

      patch admin_track_original_song_assignments_url,
            params: { assignments: { track.id => { loaded_codes: song.code, original_song_codes: '' } } }

      assert_empty track.reload.original_songs
    end

    test 'searches original song options' do
      create_original_song(code: 'ASSIGN-OPTION-001', title: 'Needle Mountain')
      create_original_song(code: 'ASSIGN-OPTION-002', title: 'Unrelated Song')

      get admin_track_original_song_assignment_options_url, params: { q: 'Needle' }

      assert_response :success
      options = response.parsed_body.fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal ['ASSIGN-OPTION-001'], option_values
      assert_match(/Needle Mountain/, options.first.fetch('label'))
    end

    test 'resolves pasted original song titles split by common delimiters' do
      first_song = create_original_song(code: 'ASSIGN-PASTE-001', title: 'Paste First')
      second_song = create_original_song(code: 'ASSIGN-PASTE-002', title: 'Paste Second')
      third_song = create_original_song(code: 'ASSIGN-PASTE-003', title: 'Paste Third')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: "#{first_song.title} / #{second_song.title}、#{third_song.code}" }

      assert_response :success
      resolutions = response.parsed_body.fetch('resolutions')
      resolution_queries = resolutions.map { |resolution| resolution.fetch('query') }
      resolution_option_values = resolutions.map { |resolution| resolution.fetch('options').pluck('value') }

      assert_equal ['Paste First', 'Paste Second', 'ASSIGN-PASTE-003'], resolution_queries
      assert_equal [[first_song.code], [second_song.code], [third_song.code]], resolution_option_values
    end

    test 'resolves slash-separated original songs independently on each pasted line' do
      first_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-001', title: '蠢々秋月　～ Mooned Insect')
      second_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-002', title: 'もう歌しか聞こえない')
      third_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-003', title: '少女綺想曲　～ Dream Battle')
      fourth_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-004', title: '恋色マスタースパーク')
      fifth_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-005', title: 'シンデレラケージ　～ Kagome-Kagome')
      sixth_song = create_original_song(code: 'ASSIGN-PASTE-ROWS-006', title: 'エクステンドアッシュ　～ 蓬莱人')

      post admin_resolve_track_original_song_assignments_url,
           params: {
             text: <<~TEXT
               #{first_song.title}/#{second_song.title}
               #{third_song.title}/#{fourth_song.title}
               #{fifth_song.title}/#{sixth_song.title}
             TEXT
           }

      assert_response :success
      resolutions = response.parsed_body.fetch('resolutions')
      resolution_queries = resolutions.map { |resolution| resolution.fetch('query') }
      resolution_option_values = resolutions.map { |resolution| resolution.fetch('options').pluck('value') }

      assert_equal [first_song.title, second_song.title, third_song.title, fourth_song.title, fifth_song.title, sixth_song.title],
                   resolution_queries
      assert_equal [[first_song.code], [second_song.code], [third_song.code], [fourth_song.code], [fifth_song.code], [sixth_song.code]],
                   resolution_option_values
    end

    test 'does not split a pasted original song title that contains common delimiters' do
      comma_song = create_original_song(code: 'ASSIGN-PASTE-DELIMITER-001', title: 'Paste、Delimiter Song')
      slash_song = create_original_song(code: 'ASSIGN-PASTE-DELIMITER-002', title: 'Paste／Delimiter Song')
      ascii_comma_song = create_original_song(code: 'ASSIGN-PASTE-DELIMITER-003', title: 'Paste, Delimiter Song')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: "#{comma_song.title}\n#{slash_song.title}\n#{ascii_comma_song.title}" }

      assert_response :success
      resolutions = response.parsed_body.fetch('resolutions')
      resolution_queries = resolutions.map { |resolution| resolution.fetch('query') }
      resolution_option_values = resolutions.map { |resolution| resolution.fetch('options').pluck('value') }

      assert_equal [comma_song.title, slash_song.title, ascii_comma_song.title], resolution_queries
      assert_equal [[comma_song.code], [slash_song.code], [ascii_comma_song.code]], resolution_option_values
    end

    test 'splits pasted songs while preserving delimiters inside known titles' do
      comma_song = create_original_song(code: 'ASSIGN-PASTE-MIXED-001', title: 'Paste、Known Song')
      slash_song = create_original_song(code: 'ASSIGN-PASTE-MIXED-002', title: 'Paste／Known Song')
      ascii_comma_song = create_original_song(code: 'ASSIGN-PASTE-MIXED-003', title: 'Paste, Known Song')
      plain_song = create_original_song(code: 'ASSIGN-PASTE-MIXED-004', title: 'Paste Plain Song')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: "#{comma_song.title}、#{slash_song.title}／#{ascii_comma_song.title},#{plain_song.title}" }

      assert_response :success
      resolutions = response.parsed_body.fetch('resolutions')
      resolution_queries = resolutions.map { |resolution| resolution.fetch('query') }
      resolution_option_values = resolutions.map { |resolution| resolution.fetch('options').pluck('value') }

      assert_equal [comma_song.title, slash_song.title, ascii_comma_song.title, plain_song.title], resolution_queries
      assert_equal [[comma_song.code], [slash_song.code], [ascii_comma_song.code], [plain_song.code]], resolution_option_values
    end

    test 'returns multiple choices for ambiguous pasted original song titles' do
      first_song = create_original_song(code: 'ASSIGN-AMBIGUOUS-001', title: 'Ambiguous Paste Song')
      second_song = create_original_song(code: 'ASSIGN-AMBIGUOUS-002', title: 'Ambiguous Paste Song')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: 'Ambiguous Paste Song' }

      assert_response :success
      options = response.parsed_body.fetch('resolutions').first.fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal [first_song.code, second_song.code], option_values
    end

    test 'resolves pasted titles with normalized spaces' do
      song = create_original_song(code: 'ASSIGN-SPACE-001', title: 'Space　Normalized Song')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: 'Space Normalized Song' }

      assert_response :success
      options = response.parsed_body.fetch('resolutions').first.fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal [song.code], option_values
    end

    test 'resolves pasted titles with compact tilde spacing' do
      song = create_original_song(code: 'ASSIGN-TILDE-001', title: '最後の一人は慣れてるから　～ Stone Goddess')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: '最後の一人は慣れてるから ～Stone Goddess' }

      assert_response :success
      options = response.parsed_body.fetch('resolutions').first.fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal [song.code], option_values
    end

    test 'resolves pasted titles with normalized question marks' do
      song = create_original_song(code: 'ASSIGN-QUESTION-001', title: 'U.N.オーエンは彼女なのか？')

      post admin_resolve_track_original_song_assignments_url,
           params: { text: 'U.N.オーエンは彼女なのか?' }

      assert_response :success
      options = response.parsed_body.fetch('resolutions').first.fetch('options')
      option_values = options.map { |option| option.fetch('value') }

      assert_equal [song.code], option_values
    end

    test 'resolves pasted titles with original song labels and wrapper quotes' do
      first_song = create_original_song(code: 'ASSIGN-LABEL-001', title: '妖魔夜行')
      second_song = create_original_song(code: 'ASSIGN-LABEL-002', title: 'U.N.オーエンは彼女なのか？')

      post admin_resolve_track_original_song_assignments_url,
           params: {
             text: <<~TEXT
               """
               原曲: 妖魔夜行
               原曲： U.N.オーエンは彼女なのか?
               """
             TEXT
           }

      assert_response :success
      resolutions = response.parsed_body.fetch('resolutions')
      resolution_queries = resolutions.map { |resolution| resolution.fetch('query') }
      resolution_option_values = resolutions.map { |resolution| resolution.fetch('options').pluck('value') }

      assert_equal ['妖魔夜行', 'U.N.オーエンは彼女なのか?'], resolution_queries
      assert_equal [[first_song.code], [second_song.code]], resolution_option_values
    end

    test 'rejects a paste exceeding the resolution limit without returning partial matches' do
      queries = Array.new(31) { |index| "Pasted song #{index}" }

      post admin_resolve_track_original_song_assignments_url, params: { text: queries.join("\n") }, as: :json

      assert_response :unprocessable_content
      assert_equal I18n.t('admin.original_song_assignments.paste_limit', count: 30), response.parsed_body.fetch('error')
      assert_not response.parsed_body.key?('resolutions')
    end

    test 'uses the query only to choose albums and keeps every track inside them' do
      album = create_catalog_album('9777777779801', tracks: 3, name: 'Query Album')
      other = create_catalog_album('9777777779802', name: 'Other Album')

      get admin_track_original_song_assignments_url, params: { q: album.tracks.order(:isrc).first.isrc }

      assert_response :success
      assert_select '.admin-original-song-album-row', count: 1
      assert_select '.admin-original-song-album-summary-count', text: /3/
      assert_no_match other.jan_code, response.body

      album_url = css_select('.admin-original-song-album-details').first['data-admin-original-song-album-url-value']
      get album_url

      assert_select 'input[name$="[original_song_codes]"]', count: 3
    end

    test 'opens a single album from its row' do
      album = create_catalog_album('9777777779811', name: 'Open Album')

      get admin_track_original_song_assignments_url, params: { q: 'Open Album', show_identifiers: '1' }

      assert_select '.admin-original-song-album-cell > a[href=?][aria-label=?]',
                    admin_track_original_song_assignments_path(album: album.jan_code, show_identifiers: '1'),
                    '「Open Album」だけを開く', text: 'この1枚を開く'
    end

    test 'copies circle and album columns of the matching albums' do
      create_catalog_album('9777777779821', name: 'Filter Album A', circle: 'Filter Circle')
      create_catalog_album('9777777779822', name: 'Filter Album B')
      create_catalog_album('9777777779823', name: 'Other Album', circle: 'Other Circle')
      linked = create_catalog_album('9777777779824', name: 'Filter Album Linked', circle: 'Filter Circle')
      linked.tracks.each { it.original_songs << create_original_song(code: 'ASSIGN-COPY-LINKED', title: 'Linked Song') }

      get admin_track_original_song_assignments_url, params: { q: 'Filter' }

      assert_equal "\tFilter Album B\nFilter Circle\tFilter Album A", album_copy_text
    end

    test 'copies every matching album even when the list is split into pages' do
      count = Admin::Resource::DEFAULT_ITEMS + 2
      count.times { create_track(jan_code: format('977777778%04d', it), isrc: format('JPCPY%07d', it)) }

      get admin_track_original_song_assignments_url

      assert_select '.admin-original-song-album-row', count: Admin::Resource::DEFAULT_ITEMS
      assert_equal count, album_copy_text.lines.size
    end

    test 'redirects the former missing album screen with its query' do
      get '/admin/original_song_missing_albums', params: { q: '幽閉 サテライト', page: '2' }

      assert_redirected_to admin_track_original_song_assignments_path(q: '幽閉 サテライト')

      get '/admin/original_song_missing_albums'

      assert_redirected_to admin_track_original_song_assignments_path
    end

    test 'does not run more queries as albums and tracks increase' do
      song = create_original_song(code: 'ASSIGN-QUERIES', title: 'Query Song')
      add_album = lambda do |number, tracks|
        create_catalog_album("977777779900#{number}", tracks:, circle: "Query Circle #{number}").tracks.each { it.original_songs << song if number.odd? }
      end

      [{}, { view: 'tracks' }, { view: 'tracks', status: 'all' }].each do |params|
        Album.transaction do
          (1..2).each { add_album.call(it, 2) }
          get(admin_track_original_song_assignments_url, params:)
          few = count_queries { get admin_track_original_song_assignments_url, params: }
          (3..8).each { add_album.call(it, 4) }
          many = count_queries { get admin_track_original_song_assignments_url, params: }

          assert_response :success
          assert_operator css_select('.adm-asg-table > tbody > tr').size, :>=, 4, params
          assert_equal few, many, params
          raise ActiveRecord::Rollback
        end
      end
    end

    test 'does not run more queries as tracks of an expanded album increase' do
      few, many = [2, 12].map do |tracks|
        album = create_catalog_album("97777777990#{tracks + 10}", tracks:)
        queries = count_queries { get admin_track_original_song_assignment_album_url(album.jan_code) }

        assert_select '.adm-asg-track', count: tracks
        queries
      end

      assert_equal few, many
    end

    private

    def album_copy_text
      css_select('.adm-page-head button[data-admin-clipboard-text-value]').first['data-admin-clipboard-text-value']
    end

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end

    def create_track(jan_code:, isrc:)
      album = Album.create!(jan_code:)
      Track.create!(album:, isrc:)
    end

    def create_spotify_album(album:, spotify_id:, image_url: nil)
      SpotifyAlbum.create!(
        album:,
        spotify_id:,
        album_type: 'album',
        name: spotify_id,
        label: Album::TOUHOU_MUSIC_LABEL,
        active: true,
        payload: {
          'available_markets' => ['JP'],
          'images' => (image_url.present? ? [{ 'url' => image_url }] : [])
        }
      )
    end

    def create_spotify_track(album:, track:, spotify_album:, spotify_id:, track_number:)
      SpotifyTrack.create!(
        album:,
        track:,
        spotify_album:,
        spotify_id:,
        name: spotify_id,
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number:,
        duration_ms: 180_000,
        payload: {}
      )
    end

    def create_original_song(code:, title:, track_number: 1)
      original = Original.find_or_create_by!(code: "#{code}-ORIGINAL") do |record|
        record.title = "#{title} Original"
        record.short_title = "#{title} Original"
        record.original_type = 'other'
        record.series_order = 900.0
      end

      OriginalSong.create!(
        code:,
        original:,
        title:,
        composer: 'ZUN',
        track_number:
      )
    end
  end
end
