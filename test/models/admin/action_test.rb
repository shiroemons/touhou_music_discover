# frozen_string_literal: true

require 'test_helper'

module Admin
  class ActionTest < ActiveSupport::TestCase
    ThreadedProgressCollector = Data.define(:progress_callback) do
      def run
        progress_callback.call(current: 0, total: 2, message: '集計を開始しています', reset: true)
        Thread.new do
          progress_callback.call(current: 1, total: 2, message: '処理中: 1/2')
        end.join

        {
          target_count: 2,
          updated: 1,
          failed: 0,
          degraded: 1,
          not_found: 0,
          error: 0,
          fetched_videos: 1
        }
      end
    end

    test 'resolves custom admin action classes' do
      Admin::Resource.all.each do |resource|
        resource.actions.each do |action|
          assert_operator action.action_class, :<, Admin::Actions::BaseAction
        end
      end
    end

    test 'marks only actions that overwrite or delete existing data as dangerous' do
      dangerous_actions = Admin::Resource.all.flat_map(&:actions).select(&:dangerous?).map(&:action_class_name)

      assert_equal %w[
        FetchAppleMusicAlbum
        FetchSpotifyAudioFeatures
        ImportTracksWithOriginalSongs
        ProcessLineMusicJanToAlbumIds
        ReplaceLineMusicAlbum
        ReviewStreamingAlbum
        UpdateAllYtmusicAlbumPayloads
        UpdateAppleMusicAlbum
        UpdateAppleMusicTrack
        UpdateLineMusicAlbum
        UpdateLineMusicTrack
        UpdateSpotifyAlbum
        UpdateSpotifyTrack
        UpdateYtmusicAlbumTrack
      ], dangerous_actions.uniq.sort
    end

    test 'explains every action in each language' do
      I18n.available_locales.intersection(%i[ja en]).each do |locale|
        I18n.with_locale(locale) do
          actions = Resource.all.flat_map(&:actions).uniq(&:key)
          unexplained = actions.map(&:key).product(%w[name hint description]).map { |key, text| "admin.actions.#{key}.#{text}" }
                               .reject { I18n.exists?(it, locale) }
          counted = actions.select { it.action_class.singleton_class.include?(Admin::Actions::TargetCountPreview) }
          uncounted = counted.map(&:key).product(%w[target_label target_count target_description no_targets run_label confirmation])
                             .map { |key, text| "admin.actions.#{key}.#{text}" }.reject { I18n.exists?(it, locale) }

          assert_empty unexplained + uncounted, locale
        end
      end
    end

    test 'names actions without the service where it is known and with it elsewhere' do
      action = Resource.find!('spotify_tracks').action_for!('fetch_missing_spotify_tracks')

      assert_equal '足りない曲を取得', action.name
      assert_equal 'Spotify の足りない曲を取得', action.label
      assert_equal '東方フラグを変更', Resource.find!('tracks').action_for!('change_touhou_flag').label
    end

    test 'never shows two actions with the same name on one screen' do
      I18n.available_locales.intersection(%i[ja en]).each do |locale|
        I18n.with_locale(locale) do
          Resource.all.each do |resource|
            resource.actions.partition(&:collection?).each do |actions|
              names = actions.map(&:name)

              assert_equal names.uniq, names, "#{locale} #{resource.key}"
            end
          end
        end
      end
    end

    test 'runs touhou flag action through custom admin implementation' do
      album = Album.create!(jan_code: '4777777777777')
      track = Track.create!(album:, isrc: 'JPABC260601')

      action = Admin::Resource.find!('albums').action_for!('change_touhou_flag')
      result = action.run

      assert_predicate result, :success?
      assert_predicate track.reload, :is_touhou?
      assert_predicate album.reload, :is_touhou?
    end

    test 'keeps the current edition when the reviewed data changed in the queue' do
      album = create_album('4777777777933')
      record = YtmusicAlbum.create!(album:, browse_id: 'reviewed-edition', name: 'Original', payload: {})
      action = Resource.find!('ytmusic_albums').action_for!('review_streaming_album')
      fields = { status: 'candidate', reason: 'アーティストを要確認' }
      fields[:expected] = action.preview(record:, fields:).fingerprint
      YtmusicAlbum.create!(album:, browse_id: 'other-edition', name: 'Other', payload: {})
      assert_no_difference 'StreamingAlbumChange.count' do
        assert_equal :error, action.run(record:, fields:).status
      end
      assert_predicate record.reload, :selected?
    end

    test 'holds and rejects editions without choosing an alternative or losing the records' do
      album = create_album('4777777777934')
      record = AppleMusicAlbum.create!(album:, apple_music_id: 'reviewed-apple', name: 'Album', label: Album::TOUHOU_MUSIC_LABEL)
      candidate = AppleMusicAlbum.create!(album:, apple_music_id: 'other-apple', name: 'Album', label: Album::TOUHOU_MUSIC_LABEL)
      resource = Resource.find!('apple_music_albums')
      action = resource.action_for!('review_streaming_album')
      %w[candidate rejected].each do |status|
        fields = { status:, reason: '別名義' }
        fields[:expected] = action.preview(record:, fields:).fingerprint

        assert_predicate action.run(record:, fields:), :success?
        assert_equal status, record.reload.selection_status
        assert_nil album.reload.apple_music_album
      end
      assert_empty resource.filter(AppleMusicAlbum.unscoped.where(album:), {})
      assert_equal [record], resource.filter(AppleMusicAlbum.unscoped.where(album:), { 'selection_status' => 'rejected' })
      assert_equal 'candidate', candidate.reload.selection_status
    end

    test 'switches Spotify editions but never holds or rejects the active one directly' do
      album = create_album('4777777777937')
      track = create_track(album, 'JPABC260709')
      current, record = %w[old new].map do |id|
        edition = SpotifyAlbum.create!(album:, spotify_id: id, active: id == 'old', name: id, total_tracks: 1,
                                       album_type: 'album', label: Album::TOUHOU_MUSIC_LABEL)
        song_id = "song-#{id}"
        SpotifyTrack.create!(album:, track:, spotify_album: edition, name: 'Song', label: edition.label, spotify_id: song_id,
                             url: "https://open.spotify.com/track/#{song_id}", track_number: 1, disc_number: 1, duration_ms: 130_000,
                             payload: { id: song_id, album: { id: }, external_ids: { isrc: track.isrc } })
        edition
      end
      action = Resource.find!('spotify_albums').action_for!('review_streaming_album')
      fields = { status: 'selected', reason: '再配信を確認' }
      fields[:expected] = action.preview(record:, fields:).fingerprint

      assert_empty StreamingAlbumReview.options(current)
      assert_predicate action.run(record:, fields:), :success?
      assert_predicate record.reload, :active?
      assert_not_predicate current.reload, :active?
      assert_equal ['song-new'], Resource.find!('spotify_tracks').search(SpotifyTrack.unscoped, 'song-').pluck(:spotify_id)
      assert_equal 1, Resource.find!('spotify_track_audio_features').action_for!('fetch_missing_spotify_audio_features').preview
    end

    test 'does not move an Apple Music album to another JAN when fetched directly by ID' do
      album = create_album('4777777777935')
      record = AppleMusicAlbum.create!(album:, apple_music_id: 'direct-apple', name: 'Existing', label: Album::TOUHOU_MUSIC_LABEL)
      api_album = Data.define(:id, :upc, :record_label, :url, :name, :track_count)
                      .new(record.apple_music_id, '4777777777936', record.label, 'https://example.org/album', 'Other', 1)
      with_singleton_method(AppleMusic::Album, :find, ->(_id) { api_album }) do
        result = Resource.find!('apple_music_albums').action_for!('fetch_apple_music_album_by_id').run(fields: { album_id: record.apple_music_id })

        assert_equal :error, result.status
        assert_includes result.message, 'JAN'
      end
      assert_equal album.id, record.reload.album_id
      assert_equal 'Existing', record.name
      assert_not Album.exists?(jan_code: api_album.upc)
    end

    test 'skips track updates if YouTube Music refuses an album refresh' do
      album = create_album('4777777777938')
      YtmusicAlbum.create!(album:, browse_id: 'degraded-edition', name: 'Existing', payload: {})
      degraded = Object.new
      degraded.define_singleton_method(:degraded?) { true }
      processed = []
      with_singleton_method(YtMusic::Album, :find, ->(_id) { degraded }) do
        with_singleton_method(YtmusicTrack, :process_album, ->(parent) { processed << parent.id }) do
          result = Resource.find!('ytmusic_albums').action_for!('update_ytmusic_album_track').run

          assert_equal :warning, result.status
          assert_includes result.message, 'degraded-edition'
        end
      end

      assert_empty processed
    end

    test 'fetches only missing Apple Music tracks by ISRC' do
      album = create_album('4777777777801')
      missing_track = create_track(album, 'JPABC260701')
      present_track = create_track(album, 'JPABC260702')
      apple_music_album = AppleMusicAlbum.create!(
        album:,
        apple_music_id: 'apple-album-1',
        name: 'Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 2
      )
      AppleMusicTrack.create!(
        album:,
        track: present_track,
        apple_music_album:,
        apple_music_id: 'apple-track-1',
        name: 'Present Apple Track',
        label: Album::TOUHOU_MUSIC_LABEL
      )
      fetched_isrcs = []
      result = nil
      fetch_by_isrc = lambda do |isrc|
        fetched_isrcs << isrc
        AppleMusicTrack.create!(
          album:,
          track: missing_track,
          apple_music_album:,
          apple_music_id: 'apple-track-2',
          name: 'Fetched Apple Track',
          label: Album::TOUHOU_MUSIC_LABEL
        )
      end

      with_singleton_method(AppleMusicClient::Track, :fetch_tracks_by_isrc, fetch_by_isrc) do
        result = Admin::Resource.find!('apple_music_albums').action_for!('fetch_missing_apple_music_albums_by_isrc').run

        assert_predicate result, :success?
      end

      assert_equal [missing_track.isrc], fetched_isrcs
      assert_includes result.message, '- 取得: 1件'
      assert_includes result.message, '- 未検出: 0件'
      assert_includes result.message, '- 取得一覧:'
      assert_includes result.message, '  - JPABC260701 - Fetched Apple Track'
      assert_includes result.message, 'Fetched Apple Track'
    end

    test 'fetches only LINE MUSIC albums that have missing tracks' do
      target_album = create_album('4777777777811')
      create_track(target_album, 'JPABC260711')
      LineMusicAlbum.create!(
        album: target_album,
        line_music_id: 'line-album-1',
        name: 'Line Album',
        total_tracks: 1
      )
      spotify_album = SpotifyAlbum.create!(
        album: target_album,
        spotify_id: 'spotify-album-line',
        album_type: 'album',
        name: 'Source Spotify Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      SpotifyTrack.create!(
        album: target_album,
        track: target_album.tracks.first,
        spotify_album:,
        spotify_id: 'spotify-track-line',
        name: 'Line Missing Source Track',
        label: Album::TOUHOU_MUSIC_LABEL
      )
      skipped_album = create_album('4777777777812')
      create_track(skipped_album, 'JPABC260712')
      processed_jan_codes = []
      result = nil

      with_singleton_method(LineMusicTrack, :process_album, ->(album) { processed_jan_codes << album.jan_code }) do
        result = Admin::Resource.find!('line_music_tracks').action_for!('fetch_missing_line_music_tracks').run

        assert_predicate result, :success?
      end

      assert_equal [target_album.jan_code], processed_jan_codes
      assert_includes result.message, '- 未検出: 1アルバム'
      assert_includes result.message, '- 未検出一覧:'
      assert_includes result.message, '  - Line Album'
      assert_includes result.message, '    - JPABC260711 - Line Missing Source Track'
      assert_includes result.message, 'Line Album'
      assert_includes result.message, 'Line Missing Source Track'
    end

    test 'fetches only YouTube Music albums that have missing tracks' do
      target_album = create_album('4777777777821')
      create_track(target_album, 'JPABC260721')
      YtmusicAlbum.create!(
        album: target_album,
        browse_id: 'ytmusic-album-1',
        name: 'YouTube Music Album',
        total_tracks: 1
      )
      apple_music_album = AppleMusicAlbum.create!(
        album: target_album,
        apple_music_id: 'apple-album-yt',
        name: 'Source Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      AppleMusicTrack.create!(
        album: target_album,
        track: target_album.tracks.first,
        apple_music_album:,
        apple_music_id: 'apple-track-yt',
        name: 'YouTube Missing Source Track',
        label: Album::TOUHOU_MUSIC_LABEL
      )
      skipped_album = create_album('4777777777822')
      create_track(skipped_album, 'JPABC260722')
      processed_jan_codes = []
      result = nil

      with_singleton_method(YtmusicTrack, :process_album, ->(album) { processed_jan_codes << album.jan_code }) do
        result = Admin::Resource.find!('ytmusic_tracks').action_for!('fetch_missing_ytmusic_tracks').run

        assert_predicate result, :success?
      end

      assert_equal [target_album.jan_code], processed_jan_codes
      assert_includes result.message, '- 未検出: 1アルバム'
      assert_includes result.message, 'YouTube Music Album'
      assert_includes result.message, 'YouTube Missing Source Track'
    end

    test 'summarizes partial YouTube Music album fetch results' do
      stats = {
        target_albums: 3,
        acquired_albums: 2,
        not_found_albums: 0,
        errors: 1,
        error_examples: ['4582736139200: YouTube Music API request failed (HTTP 403)']
      }
      result = nil

      with_singleton_method(YtmusicAlbum, :fetch_albums, ->(**_kwargs) { stats }) do
        result = Admin::Resource.find!('ytmusic_albums').action_for!('fetch_ytmusic_album').run
      end

      assert_equal :warning, result.status
      assert_includes result.message, '- 対象: 3件'
      assert_includes result.message, '- 取得: 2件'
      assert_includes result.message, '- エラー: 1件'
      assert_includes result.message, '4582736139200: YouTube Music API request failed (HTTP 403)'
    end

    test '一括取得中の短い429とクォータ超過は待機せず、再開位置を残して後続工程を完了する' do
      [SpotifyApi::RateLimitError, SpotifyApi::QuotaExceededError].each do |error_class|
        updates = []
        searches = []
        search = lambda do |query, **|
          searches << query
          raise error_class.new('Too many requests', status: 429, retry_after: 1)
        end
        stub_const(SpotifyClient::Album::Checkpoint, :KEY, "test:#{SecureRandom.uuid}") do
          with_spotify_rate_limit_cache(ActiveSupport::Cache::MemoryStore.new) do
            with_singleton_method(SpotifyApi::Album, :search, search) do
              with_action_run_method(:update!, ->(_run_id, attrs) { updates << attrs }) do
                Admin::ActionProgress.with(Admin::ActionProgress.new('run-id')) do
                  result = Admin::Resource.find!('albums').action_for!('bulk_retrieval').run

                  assert_equal :warning, result.status, result.message
                  assert_includes result.message, 'Spotify の取得をスキップ'
                  assert_includes result.message, 'HTTP 429'
                  assert_includes result.message, '配信日取得完了'
                end
              end
            end
          end

          assert_equal 1, searches.size
          assert_equal [Time.zone.today.year, 0], SpotifyClient::Album::Checkpoint.new.position
          assert_equal 0, updates.last.dig(:bulk, :retries)
          assert_equal (0..8).to_a, updates.pluck(:current).uniq
          apple = updates.find { it[:message].include?('Apple Music') }

          assert_includes apple.dig(:bulk, :spotify_skip_reason), 'HTTP 429'
        ensure
          RedisPool.get.del(SpotifyClient::Album::Checkpoint::KEY)
        end
      end
    end

    test 'Spotifyのタイムアウト時には一括取得も単独取得も成功扱いにせず再開位置を示す' do
      failure = SpotifyClient::Album::Collection::Failure.new(2025, 30, 'broken', 'Timeout')
      stopped = SpotifyClient::Album::Collection::Result.new([2026], [failure], [2025], 5, :error)
      with_singleton_method(SpotifyClient::Album, :fetch_touhou_albums, ->(**) { stopped }) do
        [%w[albums bulk_retrieval], %w[spotify_albums fetch_spotify_album]].each do |resource, action|
          result = Admin::Resource.find!(resource).action_for!(action).run

          assert_equal :error, result.status
          assert_includes result.message, '2025年 offset=30 ID=broken'
        end
      end
    end

    test 'Spotifyの部分失敗を警告し、全件失敗をエラーにする' do
      failure = SpotifyClient::Album::Collection::Failure.new(2026, 0, 'missing', 'NotFound')
      { 1 => :warning, 0 => :error }.each do |count, status|
        summary = SpotifyClient::Album::Collection::Result.new([], [failure], [], count, nil)
        with_singleton_method(SpotifyClient::Album, :fetch_touhou_albums, ->(**) { summary }) do
          result = Admin::Resource.find!('spotify_albums').action_for!('fetch_spotify_album').run

          assert_equal status, result.status
          assert_includes result.message, 'ID=missing'
        end
      end
    end

    test '一括取得では年ごとの進捗と完了した工程数を別々に記録する' do
      updates = []
      fetch = lambda do |progress_callback:, **|
        progress_callback.call(current: 17, total: 27, message: '2017年の検索結果を10件処理済み')
        SpotifyClient::Album::Collection::Result.new([2017], [], [], 10, nil)
      end

      with_singleton_method(SpotifyClient::Album, :fetch_touhou_albums, fetch) do
        with_action_run_method(:update!, ->(_run_id, attrs) { updates << attrs }) do
          Admin::ActionProgress.with(Admin::ActionProgress.new('run-id')) do
            result = Admin::Resource.find!('albums').action_for!('bulk_retrieval').run

            assert_predicate result, :success?, result.message
            assert_includes result.message, '配信日取得完了: 対象 0件'
          end
        end
      end

      spotify = updates.find { it[:message].include?('2017年') }
      apple = updates.find { it[:message].include?('Apple Music') }

      assert_equal [0, 8, { current: 17, total: 27 }], spotify.values_at(:current, :total, :step_progress)
      assert_equal [1, 8, {}], apple.values_at(:current, :total, :step_progress)
      assert_equal (0..8).to_a, updates.pluck(:current).uniq
      assert_equal [8, 8, {}], updates.last.values_at(:current, :total, :step_progress)
    end

    test '一括取得の最終工程で配信日の取得状況を記録し、未確定分があれば警告する' do
      updates = []
      factory = lambda do |apply:, progress_callback:, **|
        raise '保存が無効です' unless apply

        ThreadedProgressCollector.new(progress_callback)
      end

      with_singleton_method(SpotifyClient::Album, :fetch_touhou_albums, ->(**) { SpotifyClient::Album::Collection::Result.new([], [], [], 0, nil) }) do
        with_singleton_method(DistributionDate::YtmusicCollector, :new, factory) do
          with_action_run_method(:update!, ->(_run_id, attrs) { updates << attrs }) do
            Admin::ActionProgress.with(Admin::ActionProgress.new('run-id')) do
              result = Admin::Resource.find!('albums').action_for!('bulk_retrieval').run

              assert_equal :warning, result.status
              assert_includes result.message, '対象 2件 / 更新 1件'
            end
          end
        end
      end

      dates = updates.find { it[:message] == '処理中: 1/2' }

      assert_equal [7, 8, { current: 1, total: 2 }], dates.values_at(:current, :total, :step_progress)
    end

    test 'records YouTube Music distribution date progress from a parallel callback thread' do
      updates = []
      updates_mutex = Mutex.new
      progress = Admin::ActionProgress.new('run-id')
      collector_factory = lambda do |**options|
        ThreadedProgressCollector.new(options.fetch(:progress_callback))
      end

      with_singleton_method(DistributionDate::YtmusicCollector, :new, collector_factory) do
        with_action_run_method(:update!, ->(_run_id, attrs) { updates_mutex.synchronize { updates << attrs } }) do
          Admin::ActionProgress.with(progress) do
            result = Admin::Resource
                     .find!('ytmusic_albums')
                     .action_for!('fetch_ytmusic_distribution_dates')
                     .run

            assert_predicate result, :success?
          end
        end
      end

      assert(updates.any? { |attrs| attrs[:current] == 1 && attrs[:total] == 2 && attrs[:message] == '処理中: 1/2' })
    end

    test 'fetches only Spotify albums that have missing tracks' do
      target_album = create_album('4777777777831')
      create_track(target_album, 'JPABC260731')
      SpotifyAlbum.create!(
        album: target_album,
        spotify_id: 'spotify-album-1',
        album_type: 'album',
        name: 'Spotify Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      apple_music_album = AppleMusicAlbum.create!(
        album: target_album,
        apple_music_id: 'apple-album-spotify',
        name: 'Source Apple Album',
        label: Album::TOUHOU_MUSIC_LABEL,
        total_tracks: 1
      )
      AppleMusicTrack.create!(
        album: target_album,
        track: target_album.tracks.first,
        apple_music_album:,
        apple_music_id: 'apple-track-spotify',
        name: 'Spotify Missing Source Track',
        label: Album::TOUHOU_MUSIC_LABEL
      )
      skipped_album = create_album('4777777777832')
      create_track(skipped_album, 'JPABC260732')
      fetched_spotify_ids = []
      result = nil

      with_singleton_method(SpotifyClient::Album, :fetch_and_process_album, ->(spotify_id) { fetched_spotify_ids << spotify_id }) do
        result = Admin::Resource.find!('spotify_tracks').action_for!('fetch_missing_spotify_tracks').run

        assert_predicate result, :success?
      end

      assert_equal ['spotify-album-1'], fetched_spotify_ids
      assert_includes result.message, '- 未検出: 1アルバム'
      assert_includes result.message, 'Spotify Album'
      assert_includes result.message, 'Spotify Missing Source Track'
    end

    test 'records Spotify rate limit status when an action raises SpotifyApi::RateLimitError' do
      error = SpotifyApi::RateLimitError.new('429 Too Many Requests', status: 429, retry_after: 30)
      result = nil
      status = nil

      with_spotify_rate_limit_cache(ActiveSupport::Cache::MemoryStore.new) do
        with_singleton_method(SpotifyClient::Album, :fetch_touhou_albums, ->(**_kwargs) { raise error }) do
          result = Admin::Resource.find!('spotify_albums').action_for!('fetch_spotify_album').run
        end

        status = SpotifyRateLimit.current
      end

      assert_equal :error, result.status
      assert_equal error.message, result.message
      assert_equal 30, status.retry_after
      assert_equal 'FetchSpotifyAlbum', status.source
    end

    test 'exports the LINE MUSIC Algolia JSON after a successful replacement' do
      album = Album.create!(jan_code: "admin-line-music-algolia-#{SecureRandom.hex(4)}")
      line_music_album = LineMusicAlbum.create!(
        album:,
        line_music_id: 'admin-algolia-old',
        name: 'Admin Algolia Album',
        total_tracks: 1,
        payload: {}
      )
      replacement_result = LineMusicAlbumReplacement::Result.new('admin-algolia-old', 'admin-algolia-new', 0, 1, 0)
      replacement = Object.new
      replacement.define_singleton_method(:apply!) { |**_kwargs| replacement_result }
      exported = false
      exporter_result = LineMusicAlbumAlgoliaExporter::Result.new(
        Rails.root.join('tmp/algolia/touhou_music_line_music_for_algolia.json'),
        1
      )
      exporter_line_music_album_id = nil
      exporter = Object.new
      exporter.define_singleton_method(:export!) do
        exported = true
        exporter_result
      end

      with_singleton_method(LineMusicAlbumReplacement, :new, ->(**_kwargs) { replacement }) do
        with_singleton_method(LineMusicAlbumAlgoliaExporter, :new, lambda do |**kwargs|
          exporter_line_music_album_id = kwargs.fetch(:line_music_album).id
          exporter
        end) do
          result = Admin::Resource.find!('line_music_albums').action_for!('replace_line_music_album').run(
            record: line_music_album,
            fields: { new_line_music_id: 'admin-algolia-new' },
            action_run_id: 'admin-algolia-run'
          )

          assert_predicate result, :success?
          assert exported
          assert_equal line_music_album.id, exporter_line_music_album_id
          assert_includes result.message, 'Algolia向けJSONを出力しました'
        end
      end
    end

    private

    def create_album(jan_code)
      Album.create!(jan_code:)
    end

    def create_track(album, isrc)
      Track.create!(album:, jan_code: album.jan_code, isrc:)
    end

    def with_singleton_method(object, method_name, replacement)
      original_method = object.method(method_name)
      object.define_singleton_method(method_name, replacement)
      yield
    ensure
      object.define_singleton_method(method_name, original_method)
    end

    def with_action_run_method(method_name, replacement)
      original_method = Admin::ActionRun.method(method_name)
      Admin::ActionRun.define_singleton_method(method_name, replacement)
      yield
    ensure
      Admin::ActionRun.define_singleton_method(method_name, original_method)
    end

    # テスト環境の cache_store は null_store のため、記録内容を読み戻せるよう一時的に差し替える
    def with_spotify_rate_limit_cache(cache)
      SpotifyRateLimit.cache_store = cache
      yield
    ensure
      SpotifyRateLimit.cache_store = nil
    end
  end
end
