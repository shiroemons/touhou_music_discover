# frozen_string_literal: true

require 'test_helper'

module Admin
  # 原曲付けを1枚ずつ進める画面（?album=JAN）と、保存後の行き先。
  class OriginalSongAssignmentsAlbumModeTest < ActionDispatch::IntegrationTest
    include AdminActionRuns
    include AdminCatalogFactory

    FIRST_JAN = '9777777770903'
    SECOND_JAN = '9777777770902'
    LAST_JAN = '9777777770901'

    setup do
      @song = create_admin_original_song('ALBUM-MODE-SONG', title: 'Album Mode Song')
    end

    test 'shows every track by default and can narrow to the missing ones' do
      album = create_album(FIRST_JAN, tracks: 3)
      linked = album.tracks.find_by!(isrc: "#{FIRST_JAN}-1")
      linked.original_songs << @song

      get album_url(FIRST_JAN)

      assert_response :success
      assert_equal %w[1 2 3], track_numbers
      assert_select 'nav a[aria-current=page]', text: '全曲'
      assert_select 'input[name=?][value=?]', "assignments[#{linked.id}][original_song_codes]", @song.code
      assert_select '.adm-asg-bar', text: /未設定 2曲/

      get album_url(FIRST_JAN, status: 'missing')

      assert_equal %w[2 3], track_numbers
      assert_select 'nav a[aria-current=page]', text: '未設定だけ'
    end

    test 'puts the copyable album values and the actions in the header' do
      create_album(FIRST_JAN, name: 'Header Album', circle: 'Header Circle')
      create_album(SECOND_JAN)

      get album_url(FIRST_JAN)

      ['Header Album', 'Header Circle', FIRST_JAN].each do |value|
        assert_select '.adm-asg-bar button[data-action=?][data-admin-clipboard-text-value=?]', 'admin-clipboard#copy', value, minimum: 1
      end
      assert_select '.adm-asg-left', text: '残り 2 枚'
      assert_select '.adm-asg-acts a', text: 'とばす'
      assert_select '.adm-asg-acts button[type=submit]', text: '保存'
      assert_select '.adm-asg-acts .adm-btn--primary', count: 1
      assert_select '.adm-asg-acts .adm-btn--primary .adm-asg-save-one', text: '保存して次へ'
      assert_select '.adm-asg-acts .adm-btn--primary .adm-asg-save-all', text: '2枚を保存して次へ'
    end

    test 'focuses only the first track without original songs' do
      album = create_album(FIRST_JAN, tracks: 3)
      album.tracks.find_by!(isrc: "#{FIRST_JAN}-1").original_songs << @song

      get album_url(FIRST_JAN)

      assert_equal %w[2], track_numbers('tr[data-admin-original-song-picker-autofocus-value=true]')
    end

    test 'passes the messages for leaving and for pasted lines that do not fit' do
      create_album(FIRST_JAN)

      get album_url(FIRST_JAN)

      assert_select 'form[data-controller~=?][data-admin-original-song-leave-leave-message-value=?]',
                    'admin-original-song-leave', I18n.t('admin.original_song_assignments.leave_message')
      # 語と行数は JS が入れるので、差し込む場所を残したまま渡す。
      assert_select 'form[data-admin-original-song-leave-unresolved-message-value=?]', I18n.t('admin.original_song_assignments.unresolved_message')
      assert_select 'tr[data-admin-original-song-picker-overflow-text-value=?]', I18n.t('admin.original_song_assignments.paste_overflow')
    end

    test 'returns not found for an unknown album' do
      get album_url('0000000000000')

      assert_response :not_found
    end

    test 'offers only skipping when there is no track to save' do
      create_album(FIRST_JAN).tracks.each { it.original_songs << @song }

      get album_url(FIRST_JAN, status: 'missing')

      assert_response :success
      assert_select '.admin-original-song-album-empty'
      assert_select '.adm-asg-acts button', count: 0
      assert_select '.adm-asg-acts a', text: 'とばす'
    end

    test 'skips to the next album in order, wraps around, and keeps only the identifier setting' do
      [FIRST_JAN, SECOND_JAN, LAST_JAN].each { create_album(it) }

      { FIRST_JAN => SECOND_JAN, SECOND_JAN => LAST_JAN, LAST_JAN => FIRST_JAN }.each do |current, following|
        get album_url(current, status: 'missing', show_identifiers: '1')

        assert_select '.adm-asg-acts a[href=?]', album_path(following, show_identifiers: '1'), text: 'とばす'
      end
    end

    test 'skips to the dashboard from the last remaining album' do
      create_album(FIRST_JAN)

      get album_url(FIRST_JAN)

      assert_select '.adm-asg-acts a[href=?]', admin_root_path, text: 'とばす'
      assert_select '.adm-asg-next', count: 0
    end

    test 'lists the albums that follow in the order of skipping, without prefetching them' do
      [FIRST_JAN, SECOND_JAN, LAST_JAN].each { create_album(it, tracks: 2) }

      get album_url(SECOND_JAN, status: 'missing', show_identifiers: '1')

      following = [LAST_JAN, FIRST_JAN].map { album_path(it, show_identifiers: '1') }

      assert_equal following, css_select('.adm-asg-next a').pluck('href')
      assert_equal following.first, css_select('.adm-asg-next a.is-first').sole['href']
      assert_select '.adm-asg-acts a[href=?]', following.first, text: 'とばす'
      assert_select '.adm-asg-next[data-turbo-prefetch=false]', text: /未設定 2曲/
      assert_select 'form .adm-asg-next', count: 0
    end

    # 見えないまま読み込むと、低い画面でも知らないうちに一緒に送られる。
    test 'loads the following albums into the form only once they come into view' do
      [FIRST_JAN, SECOND_JAN, LAST_JAN].each { create_album(it, tracks: 2) }

      get album_url(FIRST_JAN, status: 'missing', show_identifiers: '1')

      frame = css_select('form turbo-frame#following-albums').sole

      assert_equal %w[lazy _top], [frame['loading'], frame['target']]
      assert_select 'form input[name$="[original_song_codes]"]', count: 2
      assert_equal([SECOND_JAN, LAST_JAN], css_select('.adm-asg-next li.adm-asg-beside a').map { Rack::Utils.parse_query(URI(it['href']).query)['album'] })

      get frame['src']

      assert_response :success
      assert_equal([SECOND_JAN, LAST_JAN], css_select('turbo-frame#following-albums section').map { it['aria-labelledby'].delete_prefix('following-') })
      assert_select 'input[name$="[original_song_codes]"]', count: 4
      # 先頭のアルバムの入力欄から、フォーカスを奪わない。
      assert_select 'tr[data-admin-original-song-picker-autofocus-value=true]', count: 0
    end

    test 'stops before the album that does not fit, without skipping it' do
      { FIRST_JAN => 10, SECOND_JAN => 10, '9777777770900' => 1 }.each { |jan_code, tracks| create_album(jan_code, tracks:) }
      create_album(LAST_JAN, tracks: 7)

      get album_url(FIRST_JAN)

      assert_equal([SECOND_JAN], css_select('.adm-asg-beside a').map { Rack::Utils.parse_query(URI(it['href']).query)['album'] })
    end

    test 'does not continue below an album that has nothing to save' do
      create_album(FIRST_JAN).tracks.each { it.original_songs << @song }
      create_album(SECOND_JAN)

      get album_url(FIRST_JAN, status: 'missing')

      assert_select '#following-albums', count: 0
    end

    test 'saves the following albums together and goes to the first one left' do
      first, second, last = [FIRST_JAN, SECOND_JAN, LAST_JAN].map { create_album(it) }
      assignments = { first => @song.code, second => '', last => @song.code }.to_h { |album, codes| [album.tracks.first.id, { original_song_codes: codes, loaded_codes: '' }] }

      patch album_path(FIRST_JAN), params: { after_save: 'next', assignments: }

      assert_redirected_to album_path(SECOND_JAN)
      assert_equal([[@song], [], [@song]], [first, second, last].map { it.tracks.first.original_songs.to_a })
    end

    test 'returns to the same album after saving' do
      album = create_album(FIRST_JAN)
      create_album(SECOND_JAN)

      save album, @song.code, status: 'missing', show_identifiers: '1'

      assert_redirected_to album_path(FIRST_JAN, status: 'missing', show_identifiers: '1')
      assert_equal '原曲の紐づけを更新しました。', flash[:notice]
      assert_equal [@song], album.tracks.first.original_songs.to_a
    end

    test 'goes to the next album after saving and keeps only the identifier setting' do
      album = create_album(FIRST_JAN)
      create_album(SECOND_JAN)

      save album, @song.code, after_save: 'next', status: 'missing', show_identifiers: '1'

      assert_redirected_to album_path(SECOND_JAN, show_identifiers: '1')
      assert_equal [@song], album.tracks.first.original_songs.to_a
    end

    test 'stays on the last album while it still has missing tracks' do
      album = create_album(FIRST_JAN, tracks: 3)

      patch album_path(FIRST_JAN), params: { after_save: 'next', assignments: { album.tracks.first.id => { original_song_codes: @song.code } } }

      assert_redirected_to album_path(FIRST_JAN)
      assert_match(/あと2曲/, flash[:notice])
    end

    test 'returns to the dashboard when everything is assigned' do
      album = create_album(FIRST_JAN)

      save album, @song.code, after_save: 'next'

      assert_redirected_to admin_root_path
      assert_equal '原曲付けが終わりました。', flash[:notice]
    end

    test 'does not move on to an album that a running bulk retrieval is still filling' do
      album = create_album(FIRST_JAN)
      album.update!(created_at: 2.hours.ago)
      create_album(SECOND_JAN)

      with_running_bulk_retrieval(enqueued_at: 1.hour.ago) do
        get album_url(FIRST_JAN)

        assert_select '.adm-asg-acts a[href=?]', admin_root_path, text: 'とばす'

        save album, @song.code, after_save: 'next'

        assert_redirected_to admin_root_path
        assert_equal '原曲の紐づけを更新しました。', flash[:notice]
      end
    end

    test 'keeps original songs linked elsewhere after the screen was opened' do
      album = create_album(FIRST_JAN, tracks: 2)
      edited, untouched = album.tracks.order(:isrc).to_a
      get album_url(FIRST_JAN)
      assignments = submitted_assignments
      untouched.original_songs << @song

      assignments[edited.id]['original_song_codes'] = @song.code
      patch album_path(FIRST_JAN), params: { assignments: }

      assert_equal [@song], edited.reload.original_songs.to_a
      assert_equal [@song], untouched.reload.original_songs.to_a
    end

    test 'removes original songs that were cleared on the screen' do
      track = create_album(FIRST_JAN).tracks.first
      track.original_songs << @song
      get album_url(FIRST_JAN)
      assignments = submitted_assignments
      assignments[track.id]['original_song_codes'] = ''
      patch album_path(FIRST_JAN), params: { assignments: }

      assert_empty track.reload.original_songs
    end

    test 'stays on the same album without saving anything when an assignment is invalid' do
      album = create_album(FIRST_JAN, tracks: 2)
      create_album(SECOND_JAN)
      valid, invalid = album.tracks.order(:isrc).to_a

      patch album_path(FIRST_JAN, show_identifiers: '1'), params: {
        after_save: 'next',
        assignments: { valid.id => { original_song_codes: @song.code }, invalid.id => { original_song_codes: 'UNKNOWN-CODE' } }
      }

      assert_redirected_to album_path(FIRST_JAN, show_identifiers: '1')
      assert_match(/UNKNOWN-CODE/, flash[:alert])
      assert_empty valid.reload.original_songs
    end

    # 画面を読み直すと、正しく付けた分の入力まで消える。
    test 'adds only a message to the open screen when an assignment is invalid' do
      valid, invalid = create_album(FIRST_JAN, tracks: 2).tracks.order(:isrc).to_a

      patch album_path(FIRST_JAN), as: :turbo_stream, params: {
        after_save: 'next',
        assignments: { valid.id => { original_song_codes: @song.code }, invalid.id => { original_song_codes: 'UNKNOWN-CODE' } }
      }

      assert_response :unprocessable_content
      assert_select 'turbo-stream', count: 1
      assert_select 'turbo-stream[action=append][target=admin-toasts] .admin-toast-item', text: /UNKNOWN-CODE/
      assert_empty valid.reload.original_songs
      assert_nil flash[:alert]
    end

    test 'does not run more queries as the following albums increase' do
      create_album(FIRST_JAN)
      few, many = [[SECOND_JAN], Array.new(12) { |index| "97777777708#{index + 10}" }].map do |jan_codes|
        jan_codes.each { create_album(it, circle: "Circle #{it}") }
        get album_url(FIRST_JAN)
        count_queries { get album_url(FIRST_JAN) }
      end

      assert_select '.adm-asg-next a', count: 13
      assert_equal few, many
    end

    test 'does not run more queries as tracks increase' do
      create_album(LAST_JAN)
      few, many = { SECOND_JAN => 2, FIRST_JAN => 12 }.map do |jan_code, tracks|
        create_album(jan_code, tracks:, circle: 'Query Circle').tracks.order(:isrc).first.original_songs << @song
        get album_url(jan_code)
        queries = count_queries { get album_url(jan_code) }

        assert_select '.adm-asg-track', count: tracks
        queries
      end

      assert_equal few, many
    end

    private

    def create_album(jan_code, **) = create_catalog_album(jan_code, **)

    def album_url(jan_code, **) = admin_track_original_song_assignments_url(album: jan_code, **)

    def album_path(jan_code, **) = admin_track_original_song_assignments_path(album: jan_code, **)

    def track_numbers(scope = 'tr') = css_select("#{scope} .adm-asg-no").map { it.text.strip }

    def submitted_assignments
      fields = css_select('input[name^=assignments]').to_h { [it['name'], it['value'].to_s] }
      Rack::Utils.parse_nested_query(fields.to_query).fetch('assignments')
    end

    def with_running_bulk_retrieval(enqueued_at:, &)
      run_id = SecureRandom.uuid
      travel_to(enqueued_at) do
        ActionRun.create!(run_id:, resource_key: 'albums', action_key: 'bulk_retrieval', action_label: '一括取得', redirect_path: '/admin', job_id: run_id)
        ActionRun.start!(run_id)
      end
      with_action_job_source(FakeActionJobSource.new({ run_id => :claimed }), &)
    end

    def save(album, codes, after_save: nil, **)
      assignments = album.tracks.to_h { [it.id, { original_song_codes: codes }] }
      patch album_path(album.jan_code, **), params: { after_save:, assignments: }.compact
    end

    # クエリキャッシュに当たった分も数える。キャッシュに頼ると、行ごとに違う値を読む変更を見逃す。
    def count_queries(&)
      count = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' }, 'sql.active_record', &)
      count
    end
  end
end
