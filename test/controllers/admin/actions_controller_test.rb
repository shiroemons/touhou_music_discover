# frozen_string_literal: true

require 'test_helper'

module Admin
  class ActionsControllerTest < ActionDispatch::IntegrationTest
    include ActiveJob::TestHelper
    include AdminActionRuns

    test '制限中はSpotifyアルバムの単独取得を画面、直接送信、待機中のジョブで止める' do
      SpotifyRateLimit.cache_store = ActiveSupport::Cache::MemoryStore.new
      SpotifyRateLimit.record!(retry_after: 7200)
      assert_no_enqueued_jobs do
        path = admin_resource_action_url('spotify_albums', 'fetch_spotify_album')
        get path

        assert_response :success
        assert_select 'button[disabled]'
        assert_select '.adm-hint', text: /本日のSpotifyカタログ/
        post path

        assert_response :redirect
        assert_match(/制限中/, flash[:alert])
        result = Admin::Action.new(action_class_name: 'FetchSpotifyAlbum').run

        assert_equal :error, result.status
        assert_match(/制限中/, result.message)
      end
    ensure
      SpotifyRateLimit.cache_store = nil
    end

    test '制限中も一括取得を受け付け、Spotifyの再開位置を変えず他の7工程を完了する' do
      SpotifyRateLimit.cache_store = ActiveSupport::Cache::MemoryStore.new
      SpotifyRateLimit.record!(retry_after: 7200)
      path = admin_resource_action_url('albums', 'bulk_retrieval')
      get path

      assert_response :success
      assert_select 'button[type=submit]:not([disabled])'
      assert_select '.adm-alert--warn', /Spotify をスキップして Apple Music/
      stub_const(SpotifyClient::Album::Checkpoint, :KEY, "test:#{SecureRandom.uuid}") do
        checkpoint = SpotifyClient::Album::Checkpoint.new
        checkpoint.with_lock { checkpoint.save(2025, 10) }
        perform_enqueued_jobs { post path }

        assert_response :redirect
        assert_equal [2025, 10], checkpoint.position
        follow_redirect!

        assert_response :success
        assert_select '#admin-action-progress h2', /警告あり/
        assert_select '.adm-bulk-steps [data-state=skipped]', /Spotify.*スキップ/m
        assert_select '.adm-bulk-steps [data-state=done]', count: 7
        assert_select '.admin-action-progress-result.adm-alert--warn', /Spotify API の制限中/
      ensure
        RedisPool.get.del(SpotifyClient::Album::Checkpoint::KEY)
      end
    ensure
      SpotifyRateLimit.cache_store = nil
    end

    teardown do
      clear_enqueued_jobs
      clear_performed_jobs
    end

    test 'switches editions only after preview and records the decision through the job' do
      album = Album.create!(jan_code: '4777777777931')
      current = YtmusicAlbum.create!(album:, browse_id: 'current-edition', name: 'Current', payload: {})
      candidate = YtmusicAlbum.create!(album:, browse_id: 'correct-edition', name: 'Candidate', payload: {})
      path = ['ytmusic_albums', candidate, 'review_streaming_album']
      fields = { status: 'selected', reason: '全曲の曲名・曲順が一致' }

      get admin_resource_url('albums', album)

      assert_response :success
      assert_select 'a[href=?]', admin_member_resource_action_path(*path)
      get admin_member_resource_action_url(*path)

      assert_response :success
      assert_select 'select[name=?] option[value=selected]', 'fields[status]'
      assert_no_enqueued_jobs do
        post admin_member_resource_action_url(*path), params: { fields: }

        assert_response :unprocessable_content
        post admin_member_resource_action_preview_url(*path), params: { fields: }

        assert_response :success
      end
      assert_select '.adm-preview', text: /current-edition/
      assert_select '.adm-preview', text: /correct-edition/
      assert_predicate current.reload, :selected?
      fields[:expected] = css_select('input[name="fields[expected]"]').first['value']
      perform_enqueued_jobs do
        post admin_member_resource_action_url(*path), params: { fields: }
      end

      assert_response :redirect
      assert_predicate candidate.reload, :selected?
      assert_equal 'candidate', current.reload.selection_status
      change = StreamingAlbumChange.find_by!(album:)

      assert_includes response.location, change.action_run_id
      get admin_resource_url('albums', album)

      assert_select 'details', text: /全曲の曲名・曲順が一致/
    end

    test 'requires a fresh preview after a change to the reviewed tracks' do
      album = Album.create!(jan_code: '4777777777932')
      edition = YtmusicAlbum.create!(album:, browse_id: 'tracked-edition', name: 'Release', payload: {})
      path = ['ytmusic_albums', edition, 'review_streaming_album']
      fields = { status: 'rejected', reason: '別のアーティスト' }
      post admin_member_resource_action_preview_url(*path), params: { fields: }
      fields[:expected] = css_select('input[name="fields[expected]"]').first['value']
      track = Track.create!(album:, isrc: 'JPABC260702')
      YtmusicTrack.create!(album:, track:, ytmusic_album: edition, playlist_id: 'list', video_id: 'added', name: 'Added')

      assert_no_enqueued_jobs do
        post admin_member_resource_action_url(*path), params: { fields: }

        assert_response :unprocessable_content
      end
      assert_predicate edition.reload, :selected?
    end

    test 'enqueues admin action job when running an action' do
      created_run = nil

      with_action_run_method(:create!, ->(**attrs) { created_run = attrs }) do
        assert_enqueued_with(job: Admin::ActionJob, queue: 'admin_actions') do
          post admin_resource_action_url('albums', 'change_touhou_flag')
        end
      end

      assert_response :redirect
      assert_match(%r{/admin/albums/actions/change_touhou_flag/runs/}, response.location)
      assert_equal 'albums', created_run.fetch(:resource_key)
      assert_equal 'change_touhou_flag', created_run.fetch(:action_key)
    end

    test 'registers the run with its job and progress page before enqueueing the job' do
      created_run = nil
      enqueued_count_at_registration = nil
      jobs = enqueued_jobs
      record_registration = lambda do |**attrs|
        created_run = attrs
        enqueued_count_at_registration = jobs.size
      end

      with_action_run_method(:create!, record_registration) do
        post admin_resource_action_url('albums', 'change_touhou_flag')
      end

      assert_equal 0, enqueued_count_at_registration
      assert_equal [created_run.fetch(:job_id)], jobs.pluck('job_id')
      assert_redirected_to created_run.fetch(:run_path)
    end

    test 'registers the member progress page for a member action' do
      album = Album.create!(jan_code: "admin-ytmusic-run-path-#{SecureRandom.hex(4)}")
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: "MPREb_admin_run_path_#{SecureRandom.hex(4)}",
        name: 'Admin YouTube Music Album',
        payload: {}
      )
      created_run = nil

      with_action_run_method(:create!, ->(**attrs) { created_run = attrs }) do
        post admin_member_resource_action_url('ytmusic_albums', ytmusic_album, 'update_ytmusic_album_payload')
      end

      assert_equal(
        admin_member_resource_action_run_path('ytmusic_albums', ytmusic_album, 'update_ytmusic_album_payload', created_run.fetch(:run_id)),
        created_run.fetch(:run_path)
      )
      assert_redirected_to created_run.fetch(:run_path)
    end

    test 'fails the run and removes uploaded files when the job cannot be enqueued' do
      upload = Tempfile.new(['tracks', '.tsv'])
      uploaded_path = nil
      Admin::ActionJob.queue_adapter.define_singleton_method(:enqueue) do |job|
        uploaded_path = job.arguments.first.dig(:fields, 'tsv_file', 'path')
        raise "uploaded file is missing: #{uploaded_path}" unless File.exist?(uploaded_path)

        raise SolidQueue::Job::EnqueueError, 'queue is down'
      end

      post admin_resource_action_url('tracks', 'import_tracks_with_original_songs'), params: {
        fields: { tsv_file: Rack::Test::UploadedFile.new(upload.path, 'text/tab-separated-values') }
      }

      assert_response :redirect
      run_id = response.location.split('/').last
      action_run = Admin::ActionRun.find!(run_id)

      assert_equal 'error', action_run.fetch('status')
      assert_equal 'queue is down', action_run.fetch('result_message')
      assert_not Dir.exist?(File.dirname(uploaded_path))
    ensure
      # queue_adapter はテスト間で共有されるため、戻さないと後に動くテストの登録まで失敗する。
      Admin::ActionJob.queue_adapter.singleton_class.remove_method(:enqueue)
      upload&.close!
    end

    test 'previews the complete before and after matrix without changing original song links' do
      candidate = create_transfer_candidate
      create_obviously_different_album_pair

      assert_no_changes -> { candidate.fetch(:target_track).original_songs.reload.count } do
        get admin_resource_action_url('tracks', 'auto_assign_original_songs')
      end

      assert_response :success
      assert_select 'h1', text: '原曲を自動で付ける'
      assert_select '#admin-navigation a[aria-current="page"]', count: 1
      assert_select '#admin-navigation a[aria-current="page"][href=?]', admin_track_original_song_assignments_path, count: 1
      assert_select '.admin-transfer-metrics dd', text: '1'
      assert_select '.admin-transfer-matrix' do
        assert_select 'caption', /Transfer Preview Album/
        assert_select 'tbody tr', count: 1
        assert_select 'td strong', text: 'Transfer Preview Track', count: 1
        assert_select 'td strong', text: 'Transfer Preview Track English', count: 1
        assert_select '.admin-transfer-status.is-match', text: 'ISRC一致（表記違い）'
        assert_select '.admin-transfer-similarity meter[min="0"][max="100"]', count: 1
        assert_select '.admin-transfer-status.is-planned', text: '移行予定'
        assert_select '.admin-transfer-originals li', count: 1 do
          assert_select 'code', text: 'PREVIEW-ORIGINAL-SONG'
          assert_select 'span', text: 'Preview Original Song'
        end
      end
      assert_select 'button[type=submit]:not([disabled])', text: '1曲を自動紐づけ'
      assert_select '.admin-action-notice', /既存リンクの上書きや削除は行いません/
      assert_select '.admin-action-checklist li', text: /外部API/, count: 0
      assert_select '.admin-transfer-exclusions', count: 0
      assert_select '*', text: 'Rejected Preview Album', count: 0
    end

    test 'does not enqueue the auto-link action when no safe candidates exist' do
      assert_no_enqueued_jobs do
        post admin_resource_action_url('tracks', 'auto_assign_original_songs')
      end

      assert_redirected_to admin_resource_action_path('tracks', 'auto_assign_original_songs')
      assert_equal I18n.t('admin.actions.auto_assign_original_songs.no_candidates'), flash[:alert]
    end

    test 'renders YouTube Music member action forms' do
      album = Album.create!(jan_code: "admin-ytmusic-action-#{SecureRandom.hex(4)}")
      ytmusic_album = YtmusicAlbum.create!(
        album:,
        browse_id: "MPREb_admin_action_#{SecureRandom.hex(4)}",
        name: 'Admin YouTube Music Album',
        payload: {}
      )

      %w[update_ytmusic_album_payload fetch_ytmusic_album_distribution_date].each do |action_key|
        get admin_member_resource_action_url('ytmusic_albums', ytmusic_album, action_key)

        assert_response :success
        assert_select 'h1', text: Admin::Resource.find!('ytmusic_albums').action_for!(action_key).label
        assert_select 'form[action=?]', admin_member_resource_action_path('ytmusic_albums', ytmusic_album, action_key), count: 1
      end
    end

    test 'requires a replacement preview before allowing the LINE MUSIC album update' do
      album = Album.create!(jan_code: "admin-line-music-replacement-#{SecureRandom.hex(4)}")
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-old-line-album',
        name: 'Admin LINE MUSIC Album',
        total_tracks: 1,
        payload: {}
      )

      get admin_member_resource_action_url('line_music_albums', line_music_album, 'replace_line_music_album')

      assert_response :success
      assert_select 'form[action=?]', admin_member_resource_action_preview_path('line_music_albums', line_music_album, 'replace_line_music_album'), count: 1
      assert_select 'button[type=submit]', text: '照合結果を表示', count: 1
      assert_select 'input[name="fields[expected_old_line_music_id]"][value="admin-old-line-album"]', count: 1

      post admin_member_resource_action_preview_url('line_music_albums', line_music_album, 'replace_line_music_album'), params: {
        fields: {
          new_line_music_id: '',
          new_url: '',
          expected_old_line_music_id: 'admin-old-line-album'
        }
      }

      assert_response :success
      assert_select '.adm-alert--crit', text: /新しいLINE MUSICアルバムIDを入力してください/
      assert_select 'button[type=submit]', text: '照合結果を表示', count: 1
      assert_no_enqueued_jobs
    end

    test 'renders a successful LINE MUSIC replacement preview before enqueueing it' do
      album = Album.create!(jan_code: "admin-line-music-preview-#{SecureRandom.hex(4)}")
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-preview-old',
        name: 'Admin Preview Album',
        total_tracks: 1,
        payload: {}
      )
      api_album = Struct.new(:album_id, :album_title, :track_total_count).new('admin-preview-new', 'Admin Preview Album', 1)
      plan = LineMusicAlbumReplacement::Plan.new(
        line_music_album,
        api_album,
        [],
        [],
        'https://music.line.me/webapp/album/admin-preview-new',
        'admin-preview-old',
        { 'album' => {}, 'tracks' => [] },
        { 'album' => {}, 'tracks' => [] },
        { 'created' => 0, 'updated' => 1, 'removed' => 0, 'unchanged' => 0 },
        []
      )

      with_replacement_prepare(-> { plan }) do
        post admin_member_resource_action_preview_url('line_music_albums', line_music_album, 'replace_line_music_album'), params: {
          fields: {
            new_line_music_id: 'admin-preview-new',
            new_url: '',
            expected_old_line_music_id: 'admin-preview-old'
          }
        }
      end

      assert_response :success
      assert_select 'h3', text: '差し替え前後の照合結果'
      assert_select '.admin-action-status-pill', text: 'プレビュー（未更新）'
      assert_select 'button.adm-btn--danger[type=submit]:not([disabled])', text: /差し替えを実行/
      assert_select 'form[action=?]', admin_member_resource_action_path('line_music_albums', line_music_album, 'replace_line_music_album'), count: 1
      assert_no_enqueued_jobs
    end

    test 'offers a response link for each detected LINE MUSIC replacement candidate' do
      album = Album.create!(jan_code: "admin-line-music-detection-#{SecureRandom.hex(4)}")
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-detection-old',
        name: 'Admin Detection Album',
        total_tracks: 1,
        payload: {}
      )
      candidate = Data.define(:album_id, :album_title, :release_date, :track_total_count).new(
        'admin-detection-new',
        'Admin Detection Album',
        Date.new(2026, 5, 4),
        1
      )
      plan = LineMusicAlbumReplacementDetector::Plan.new(line_music_album, [candidate], ['Admin Detection Album'], [])
      expected_path = admin_member_resource_action_path(
        'line_music_albums',
        line_music_album,
        'replace_line_music_album',
        new_line_music_id: candidate.album_id
      )

      with_detector_prepare(-> { plan }) do
        assert_no_difference -> { LineMusicAlbumReplacementCandidate.count } do
          get admin_member_resource_action_url('line_music_albums', line_music_album, 'detect_line_music_album_replacement')
        end
      end

      assert_response :success
      assert_select 'a[href=?]', expected_path, text: 'この候補で対応', count: 1
    end

    test 'prefills the selected replacement candidate in the replacement form' do
      album = Album.create!(jan_code: "admin-line-music-selected-#{SecureRandom.hex(4)}")
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-selected-old',
        name: 'Admin Selected Album',
        total_tracks: 1,
        payload: {}
      )
      LineMusicAlbumReplacementCandidate.create!(
        line_music_album:,
        line_music_id: 'admin-selected-new',
        name: 'Admin Selected Album',
        url: 'https://music.line.me/webapp/album/admin-selected-new',
        total_tracks: 1,
        payload: {}
      )

      get admin_member_resource_action_url(
        'line_music_albums',
        line_music_album,
        'replace_line_music_album',
        new_line_music_id: 'admin-selected-new'
      )

      assert_response :success
      assert_select 'input[name="fields[new_line_music_id]"][value="admin-selected-new"]', count: 1
      assert_select 'input[name="fields[new_url]"][value="https://music.line.me/webapp/album/admin-selected-new"]', count: 1
      assert_equal(['照合前'], css_select('.admin-action-status-pill').map { it.text.strip })
      assert_select 'button.adm-btn--primary[type=submit]', text: '照合結果を表示'
    end

    test 'shows a queued action without presenting it as running' do
      run_id = create_action_run

      get admin_resource_action_run_url('albums', 'change_touhou_flag', run_id)

      assert_response :success
      assert_select '#admin-action-progress[data-status="queued"][data-polling="true"]'
      assert_select '[data-admin-action-progress-target=?][role=?][hidden]', 'error', 'alert', count: 1
      assert_select 'button[data-admin-action-progress-target=?][data-action=?]',
                    'retry', 'admin-action-progress#retry', text: '進捗を再取得'
      assert_select '#admin-action-progress h2', text: I18n.t('admin.actions.progress.statuses.queued')
      assert_select '.admin-action-progress-percent', text: '—'
      assert_select '.admin-action-progress-meter.is-indeterminate', count: 0
      assert_select '.admin-action-progress-meta', text: /#{Regexp.escape(I18n.t('admin.actions.progress.queued'))}/
      assert_select '.admin-action-progress-result', count: 0
    ensure
      RedisPool.get.del("admin:action_runs:#{run_id}") if run_id
    end

    test 'shows an indeterminate running state after the background job starts' do
      run_id = create_action_run
      Admin::ActionRun.start!(run_id)

      get admin_resource_action_run_url('albums', 'change_touhou_flag', run_id)

      assert_response :success
      assert_select '#admin-action-progress[data-status="processing"][data-polling="true"]'
      assert_select '#admin-action-progress h2', text: I18n.t('admin.actions.progress.statuses.processing')
      assert_select '.admin-action-progress-percent', text: '0%'
      assert_select '.admin-action-progress-meter.is-indeterminate', count: 1
      assert_select '.admin-action-progress-meter[aria-valuenow]', count: 0
      assert_select '.admin-action-progress-result', count: 0
    ensure
      RedisPool.get.del("admin:action_runs:#{run_id}") if run_id
    end

    test 'Spotify単独取得の部分失敗を成功として表示しない' do
      run_id = create_action_run(resource_key: 'spotify_albums', action_key: 'fetch_spotify_album')
      Admin::ActionRun.start!(run_id)
      Admin::ActionRun.complete!(run_id, Admin::ActionResult.new(status: :warning, message: 'Spotify アルバム 失敗1件'))
      get admin_resource_action_run_url('spotify_albums', 'fetch_spotify_album', run_id)

      assert_response :success
      assert_select '#admin-action-progress h2', /警告あり/
      assert_select '.admin-action-progress-result.adm-alert--warn', /失敗1件/
      assert_select '.admin-action-progress-result.is-success', count: 0
    end

    test '一括取得の工程と工程内の進捗を表示し、次の工程に前の件数を残さない' do
      run_id = create_action_run(action_key: 'bulk_retrieval', action_label: '一括取得')
      Admin::ActionRun.start!(run_id)
      progress = Admin::ActionProgress.new(run_id)
      progress.start_bulk
      progress.update_step(current: 17, total: 27, message: 'Spotify アルバムを確認中（2017年の検索結果を190件処理済み）')
      url = admin_resource_action_run_url('albums', 'bulk_retrieval', run_id)

      get url

      assert_response :success
      assert_select '#admin-action-progress h2', '実行中 · 工程 1 / 8'
      assert_select '.admin-action-progress-percent', '63%'
      assert_select '.admin-action-progress-meter[aria-valuenow="63"][aria-label="工程 1 / 8"]'
      assert_select '.admin-action-progress-meta', %r{17 / 27 年分を処理済み}
      assert_select '.admin-action-progress-meta', /2017年の検索結果を190件処理済み/
      assert_select '.adm-bulk-steps li', count: 8
      assert_select '.adm-bulk-steps li:last-child', /YouTube Music 配信日/
      assert_select '.adm-bulk-steps [aria-current=step]', /Spotify/
      assert_select '.adm-bulk-steps [data-state=pending]', count: 7
      assert_select '.adm-bulk-activity', /Apple Music/

      progress.advance(message: 'Apple Music アルバムとトラックを取得しています')
      get url

      assert_select '#admin-action-progress h2', '実行中 · 工程 2 / 8'
      assert_select '.admin-action-progress-meter.is-indeterminate'
      assert_select '.admin-action-progress-percent', '—'
      assert_select '.adm-bulk-steps [data-state=done]', count: 1
      assert_select '.admin-action-progress-meta', text: /年分/, count: 0

      progress.update_step(current: 2, total: 5, message: 'Apple Music')
      get admin_resource_action_run_progress_url('albums', 'bulk_retrieval', run_id),
          headers: { 'Accept' => Mime[:turbo_stream].to_s }

      assert_includes response.body, '40%'
      assert_includes response.body, '2 / 5'

      Admin::ActionRun.complete!(run_id, Admin::ActionResult.new(status: :success, message: '完了'))
      get url

      assert_select '#admin-action-progress h2', '完了'
      assert_select '.admin-action-progress-percent', '100%'
      assert_select '.admin-action-progress-meta .adm-num', '8 / 8'
      assert_select '.adm-bulk-steps [data-state=done]', count: 8
      assert_select '.adm-bulk-activity', count: 0

      Admin::ActionRun.complete!(run_id, Admin::ActionResult.new(status: :warning, message: '配信日算出失敗 1件'))
      get url

      assert_select '.admin-action-progress-result.adm-alert--warn', /配信日算出失敗 1件/
    end

    test '配信日取得の追加前に完了した一括取得は7工程で表示する' do
      run_id = create_action_run(action_key: 'bulk_retrieval')
      Admin::ActionRun.update!(run_id, status: 'completed', current: 7, total: 7)
      get admin_resource_action_run_url('albums', 'bulk_retrieval', run_id)

      assert_select '.adm-bulk-steps li', count: 7
      assert_select '.adm-bulk-steps [data-state=done]', count: 7
      assert_select '.adm-bulk-activity', count: 0
    end

    test '進捗が止まっている時間と担当ワーカーの応答、再試行までの時間を区別する' do
      run_id = create_action_run(action_key: 'bulk_retrieval', job_id: 'import')
      url = admin_resource_action_run_url('albums', 'bulk_retrieval', run_id)
      progress = Admin::ActionProgress.new(run_id)
      travel_to(Time.current.change(usec: 0)) do
        Admin::ActionRun.start!(run_id)
        progress.start_bulk
        travel 20.seconds
        progress.update_step(current: 4, total: 10, message: 'Spotify')
        with_action_job_source(FakeActionJobSource.new({ 'import' => :claimed })) { get url }

        assert_select '.adm-bulk-activity', /あと約30秒/
        assert_select '.adm-bulk-activity', /進捗あり/

        travel 70.seconds
        source = FakeActionJobSource.new({ 'import' => :claimed }, last_worker_heartbeat_at: 3.seconds.ago)
        with_action_job_source(source) { get url }

        assert_select '.adm-bulk-activity', /進捗の更新待ち/
        assert_select '.adm-bulk-activity', /担当ワーカーの応答 3秒前/
        assert_select '.adm-bulk-activity', text: /あと約/, count: 0

        progress.bulk.retry_in(35, 'Spotify のリクエスト制限')
        with_action_job_source(source) { get url }

        assert_select '.adm-bulk-activity', /あと35秒で再試行/
        assert_select '.adm-bulk-activity', text: /更新待ち/, count: 0
      end
    end

    test '実行中に追加されたアルバムと配信データを別々に表示し、失敗後にも残す' do
      run_id = create_action_run(action_key: 'bulk_retrieval')
      Admin::ActionRun.start!(run_id)
      progress = Admin::ActionProgress.new(run_id)
      progress.start_bulk
      Admin::ActionProgress.with(progress) do
        album = Album.create!(jan_code: '9876543210099')
        SpotifyAlbum.create!(album:, spotify_id: 'report', label: Album::TOUHOU_MUSIC_LABEL, name: 'Test', album_type: 'album')
        progress.update_step(current: 1, total: 27, message: 'Spotify')
      end
      get admin_resource_action_run_progress_url('albums', 'bulk_retrieval', run_id),
          headers: { 'Accept' => Mime[:turbo_stream].to_s }

      assert_includes response.body, '<dt>アルバム</dt><dd>+1</dd>'
      assert_includes response.body, '<td>+1</td>'

      Admin::ActionRun.fail!(run_id, StandardError.new('接続失敗'))
      get admin_resource_action_run_url('albums', 'bulk_retrieval', run_id)

      assert_select '.adm-bulk-steps [data-state=failed]', /Spotify/
      assert_select '.adm-bulk-steps [data-state=pending]', text: /未実行/, count: 7
      assert_select '.adm-bulk-additions dd', text: '+1', count: 1
      assert_select '.adm-bulk-activity', count: 0
    end

    test 'shows a pre-progress failure once without a zero progress count' do
      run_id = create_action_run
      error_message = 'uninitialized constant Admin::Example'
      Admin::ActionRun.update!(
        run_id,
        status: 'error',
        current: 0,
        total: 0,
        message: error_message,
        result_message: error_message,
        result_status: 'error'
      )

      get admin_resource_action_run_url('albums', 'change_touhou_flag', run_id)

      assert_response :success
      assert_select '#admin-action-progress[data-status="error"][data-polling="false"]'
      assert_select '.admin-action-progress-percent', text: '—'
      assert_select '.admin-action-progress-meter[aria-valuenow]', count: 0
      assert_select '.admin-action-progress-meta', text: /進捗の記録を開始する前に失敗しました。/
      assert_select '.admin-action-progress-meta', text: %r{0 / 0}, count: 0
      assert_select '.admin-action-progress-result-content p', text: error_message, count: 1
      assert_equal 1, response.body.scan(error_message).size
      assert_select '.adm-action-foot a[href=?]', admin_resource_action_path('albums', 'change_touhou_flag'), text: 'もう一度実行'
    ensure
      RedisPool.get.del("admin:action_runs:#{run_id}") if run_id
    end

    test 'progress response explicitly reports whether polling should continue' do
      run_id = create_action_run

      get admin_resource_action_run_progress_url('albums', 'change_touhou_flag', run_id),
          headers: { 'Accept' => Mime[:turbo_stream].to_s }

      assert_response :success
      assert_equal 'true', response.headers['X-Admin-Action-Polling']
      assert_no_match 'adm-action-foot', response.body

      Admin::ActionRun.update!(run_id, status: 'completed')

      get admin_resource_action_run_progress_url('albums', 'change_touhou_flag', run_id),
          headers: { 'Accept' => Mime[:turbo_stream].to_s }

      assert_response :success
      assert_equal 'false', response.headers['X-Admin-Action-Polling']
      assert_match %r{<a class="adm-btn" href="/admin">次にやることを見る</a>}, response.body
    ensure
      RedisPool.get.del("admin:action_runs:#{run_id}") if run_id
    end

    test 'stops polling and shows an interrupted run as failed' do
      run_id = travel(-1.minute) { create_action_run(job_id: 'interrupted-job') }
      Admin::ActionRun.update!(run_id, status: 'processing', current: 3, total: 7)

      with_action_job_source(FakeActionJobSource.new({ 'interrupted-job' => :failed })) do
        get admin_resource_action_run_progress_url('albums', 'change_touhou_flag', run_id),
            headers: { 'Accept' => Mime[:turbo_stream].to_s }

        assert_response :success
        assert_equal 'false', response.headers['X-Admin-Action-Polling']

        get admin_resource_action_run_url('albums', 'change_touhou_flag', run_id)
      end

      assert_response :success
      assert_select '#admin-action-progress[data-status="error"][data-polling="false"]'
      assert_select '.admin-action-progress-result-content', text: /途中で止まりました/
    end

    test 'keeps polling while the job waits for the same action to finish' do
      run_id = travel(-1.hour) { create_action_run(job_id: 'blocked-job') }

      with_action_job_source(FakeActionJobSource.new({ 'blocked-job' => :blocked })) do
        get admin_resource_action_run_progress_url('albums', 'change_touhou_flag', run_id),
            headers: { 'Accept' => Mime[:turbo_stream].to_s }
      end

      assert_response :success
      assert_equal 'true', response.headers['X-Admin-Action-Polling']
      assert_equal 'queued', Admin::ActionRun.find!(run_id).fetch('status')
    end

    private

    def create_action_run(**)
      run_id = SecureRandom.uuid
      Admin::ActionRun.create!(
        run_id:,
        resource_key: 'albums',
        action_key: 'change_touhou_flag',
        action_label: '東方フラグを変更',
        redirect_path: '/admin/albums',
        **
      )
      run_id
    end

    def with_action_run_method(method_name, replacement)
      original = Admin::ActionRun.method(method_name)
      Admin::ActionRun.define_singleton_method(method_name, replacement)
      yield
    ensure
      Admin::ActionRun.define_singleton_method(method_name, original)
    end

    def with_replacement_prepare(replacement)
      original_method = LineMusicAlbumReplacement.instance_method(:prepare)
      LineMusicAlbumReplacement.define_method(:prepare, &replacement)
      yield
    ensure
      LineMusicAlbumReplacement.define_method(:prepare, original_method)
    end

    def with_detector_prepare(replacement)
      original_method = LineMusicAlbumReplacementDetector.instance_method(:prepare)
      LineMusicAlbumReplacementDetector.define_method(:prepare, &replacement)
      yield
    ensure
      LineMusicAlbumReplacementDetector.define_method(:prepare, original_method)
    end

    def create_transfer_candidate
      circle = Circle.create!(name: 'Transfer Preview Circle')
      source_album = Album.create!(jan_code: '4990000000001')
      target_album = Album.create!(jan_code: '4990000000002')
      CirclesAlbum.create!(album: source_album, circle:)
      CirclesAlbum.create!(album: target_album, circle:)
      source_track = Track.create!(album: source_album, isrc: 'JPPREVIEW001')
      target_track = Track.create!(album: target_album, isrc: 'JPPREVIEW001')
      original = Original.create!(
        code: 'PREVIEW-ORIGINAL',
        title: 'Preview Original',
        short_title: 'Preview',
        original_type: 'other',
        series_order: 999
      )
      original_song = OriginalSong.create!(
        code: 'PREVIEW-ORIGINAL-SONG',
        original:,
        title: 'Preview Original Song',
        composer: 'ZUN',
        track_number: 1
      )
      TracksOriginalSong.create!(track: source_track, original_song:)
      source_catalog = SpotifyAlbum.create!(
        album: source_album,
        spotify_id: 'preview-source-album',
        album_type: 'album',
        name: 'Transfer Preview Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1,
        active: true,
        payload: {}
      )
      target_catalog = SpotifyAlbum.create!(
        album: target_album,
        spotify_id: 'preview-target-album',
        album_type: 'album',
        name: 'Transfer Preview Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1,
        active: true,
        payload: {}
      )
      [source_catalog, target_catalog]
        .zip([source_track, target_track], ['Transfer Preview Track', 'Transfer Preview Track English'])
        .each do |catalog, track, name|
          SpotifyTrack.create!(
            album: catalog.album,
            track:,
            spotify_album: catalog,
            spotify_id: "preview-track-#{catalog.id}",
            name:,
            label: Album::TOUHOU_MUSIC_LABEL,
            disc_number: 1,
            track_number: 1,
            payload: {}
          )
        end

      { target_track: }
    end

    def create_obviously_different_album_pair
      circle = Circle.create!(name: 'Rejected Preview Circle')
      source_album = Album.create!(jan_code: '4990000000011')
      target_album = Album.create!(jan_code: '4990000000012')
      CirclesAlbum.create!(album: source_album, circle:)
      CirclesAlbum.create!(album: target_album, circle:)
      source_tracks = [
        Track.create!(album: source_album, isrc: 'JPREJECT001'),
        Track.create!(album: source_album, isrc: 'JPREJECT002')
      ]
      target_track = Track.create!(album: target_album, isrc: 'JPREJECT101')
      original = Original.create!(
        code: 'REJECTED-PREVIEW-ORIGINAL',
        title: 'Rejected Preview Original',
        short_title: 'Rejected Preview',
        original_type: 'other',
        series_order: 999
      )
      song = OriginalSong.create!(
        code: 'REJECTED-PREVIEW-SONG',
        original:,
        title: 'Rejected Preview Song',
        composer: 'ZUN',
        track_number: 1
      )
      TracksOriginalSong.create!(track: source_tracks.first, original_song: song)
      source_catalog = SpotifyAlbum.create!(
        album: source_album,
        spotify_id: 'rejected-preview-source-album',
        album_type: 'album',
        name: 'Rejected Preview Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 2,
        active: true,
        payload: {}
      )
      target_catalog = SpotifyAlbum.create!(
        album: target_album,
        spotify_id: 'rejected-preview-target-album',
        album_type: 'album',
        name: 'Rejected Preview Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1,
        active: true,
        payload: {}
      )
      source_tracks.each_with_index do |track, index|
        create_preview_spotify_track(source_catalog, track, "Rejected Source #{index + 1}", index + 1)
      end
      create_preview_spotify_track(target_catalog, target_track, 'Rejected Source 1', 1)
    end

    def create_preview_spotify_track(catalog, track, name, track_number)
      SpotifyTrack.create!(
        album: catalog.album,
        track:,
        spotify_album: catalog,
        spotify_id: "preview-track-#{SecureRandom.hex(5)}",
        name:,
        label: Album::TOUHOU_MUSIC_LABEL,
        disc_number: 1,
        track_number:,
        payload: {}
      )
    end
  end
end
