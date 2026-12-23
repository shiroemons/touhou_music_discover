# frozen_string_literal: true

require 'fileutils'

module Admin
  module Actions
    class BaseAction
      class << self
        attr_accessor :action_name

        def missing_track_album_scope(track_scope, album_association)
          Album
            .unscoped
            .where(jan_code: track_scope.select(:jan_code))
            .where
            .associated(album_association)
        end
      end

      attr_reader :response
      attr_writer :progress_recorder

      def initialize
        @response = { messages: [] }
      end

      def inform(message = nil)
        add_message(:info, message)
      end

      def succeed(message = nil)
        add_message(:success, message)
      end

      def warn(message = nil)
        add_message(:warning, message)
      end

      def error(message = nil)
        add_message(:error, message)
      end

      def reload; end

      private

      attr_reader :progress_recorder

      def add_message(type, message)
        response[:messages] << { type:, body: message.to_s }
      end

      def progress_percent(count, total)
        return 100 if total.zero?

        (count * 100.0 / total).round(1)
      end

      def record_progress(current:, total:, message:, reset: false)
        if reset
          progress_recorder&.start(total:, message:)
        else
          progress_recorder&.update(current:, total:, message:)
        end
      end

      def albums_with_missing_tracks(track_scope, album_association:, includes: [])
        scope = self.class.missing_track_album_scope(track_scope, album_association)

        includes.present? ? scope.includes(*includes) : scope
      end

      def fetch_missing_tracks_by_album(service_name:, track_scope:, album_association:, target_association:, includes: [])
        albums = albums_with_missing_tracks(track_scope, album_association:, includes:)
        total_count = albums.count
        stats = {
          target_albums: total_count,
          acquired_tracks: 0,
          completed_albums: 0,
          partial_albums: 0,
          not_found_albums: 0,
          errors: 0,
          acquired_examples: [],
          not_found_examples: [],
          partial_examples: [],
          error_examples: []
        }
        Admin::ActionProgress.start(total: total_count, message: "#{service_name}の未取得楽曲を取得しています")

        albums.find_each.with_index(1) do |album, index|
          before_count = missing_track_count(album, target_association)
          missing_tracks = missing_track_examples(album, target_association)
          Admin::ActionProgress.update(
            current: index - 1,
            total: total_count,
            message: "#{service_name}: #{index}/#{total_count} #{album_display_name(album)} を処理中 " \
                     "(未取得#{before_count}件: #{missing_tracks})"
          )

          begin
            yield album
            after_count = missing_track_count(album, target_association)
            record_album_fetch_outcome(stats, album:, before_count:, after_count:, target_association:)
            progress_context = {
              service_name:,
              index:,
              total_count:,
              album:,
              before_count:,
              after_count:,
              stats:
            }
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: album_fetch_progress_message(progress_context)
            )
          rescue *SpotifyRetry::RATE_LIMIT_ERRORS
            raise
          rescue StandardError => e
            stats[:errors] += 1
            append_example(stats, :error_examples, "#{album_display_name(album)}: #{e.class}")
            Rails.logger.error("[Admin::Actions] #{service_name} missing track fetch failed for JAN #{album.jan_code}: #{e.class} - #{e.message}")
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: "#{service_name}: #{index}/#{total_count} #{album_display_name(album)} エラー (#{e.class})"
            )
          end
        end

        stats
      end

      def missing_track_count(album, target_association)
        missing_track_scope(album, target_association).count
      end

      def missing_track_scope(album, target_association)
        Track.unscoped.where(jan_code: album.jan_code).public_send("missing_#{target_association}")
      end

      def record_album_fetch_outcome(stats, album:, before_count:, after_count:, target_association:)
        acquired_count = [before_count - after_count, 0].max
        stats[:acquired_tracks] += acquired_count
        append_example(stats, :acquired_examples, "#{album_display_name(album)}: 取得#{acquired_count}件") if acquired_count.positive?

        if after_count.zero?
          stats[:completed_albums] += 1
        elsif acquired_count.positive?
          stats[:partial_albums] += 1
          append_example(
            stats,
            :partial_examples,
            album_track_example(album, count_label: "残り#{after_count}件", target_association:)
          )
        else
          stats[:not_found_albums] += 1
          append_example(
            stats,
            :not_found_examples,
            album_track_example(album, count_label: "未取得#{after_count}件", target_association:)
          )
        end
      end

      def album_fetch_progress_message(context)
        service_name = context.fetch(:service_name)
        index = context.fetch(:index)
        total_count = context.fetch(:total_count)
        album = context.fetch(:album)
        before_count = context.fetch(:before_count)
        after_count = context.fetch(:after_count)
        stats = context.fetch(:stats)
        acquired_count = [before_count - after_count, 0].max
        outcome = if after_count.zero?
                    '取得完了'
                  elsif acquired_count.positive?
                    "一部取得(取得#{acquired_count}件/残り#{after_count}件)"
                  else
                    "未検出(残り#{after_count}件)"
                  end

        "#{service_name}: #{index}/#{total_count} #{album_display_name(album)} #{outcome} " \
          "(累計 取得#{stats[:acquired_tracks]}件 / 完了#{stats[:completed_albums]}アルバム / " \
          "一部#{stats[:partial_albums]}アルバム / 未検出#{stats[:not_found_albums]}アルバム / エラー#{stats[:errors]}件)"
      end

      def album_display_name(album)
        name = album.line_music_album&.name ||
               album.ytmusic_album&.name ||
               album.spotify_album&.name ||
               album.apple_music_album&.name
        name.present? ? "#{name} (JAN #{album.jan_code})" : "JAN #{album.jan_code}"
      end

      def track_display_name(track)
        name = track.name.presence || '曲名未取得'
        "#{track.isrc} - #{name}"
      end

      def spotify_track_display_name(spotify_track)
        name = spotify_track.name.presence || spotify_track.track&.name.presence || '曲名未取得'
        isrc = spotify_track.track&.isrc
        isrc.present? ? "#{isrc} - #{name}" : "#{spotify_track.spotify_id} - #{name}"
      end

      def missing_track_examples(album, target_association, limit: 3)
        missing_tracks(album, target_association, limit:).map { |track| track_display_name(track) }.presence&.join(', ') || 'なし'
      end

      def album_track_example(album, count_label:, target_association:)
        lines = ["#{album_display_name(album)}: #{count_label}"]
        lines.concat(missing_tracks(album, target_association).map { |track| "    - #{track_display_name(track)}" })
        lines.join("\n")
      end

      def missing_tracks(album, target_association, limit: nil)
        scope = missing_track_scope(album, target_association)
                .includes(:spotify_tracks, :apple_music_tracks)
                .order(:isrc)
        scope = scope.limit(limit) if limit.present?
        scope.to_a
      end

      def album_fetch_summary(service_name, stats)
        lines = [
          "#{service_name}未取得楽曲",
          "- 対象: #{stats[:target_albums]}アルバム",
          "- 取得: #{stats[:acquired_tracks]}件",
          "- 完了: #{stats[:completed_albums]}アルバム",
          "- 一部取得: #{stats[:partial_albums]}アルバム",
          "- 未検出: #{stats[:not_found_albums]}アルバム",
          "- エラー: #{stats[:errors]}件",
          *fetch_summary_example_lines(stats)
        ]
        lines.join("\n")
      end

      def fetch_summary_example_lines(stats)
        [
          summary_example_line('取得一覧', stats[:acquired_examples]),
          summary_example_line('一部取得一覧', stats[:partial_examples]),
          summary_example_line('未検出一覧', stats[:not_found_examples]),
          summary_example_line('エラー一覧', stats[:error_examples])
        ].compact
      end

      def summary_example_line(label, examples)
        return if examples.blank?

        ["- #{label}:", *examples.map { |example| "  - #{example}" }].join("\n")
      end

      def append_example(stats, key, value)
        stats[key] << value
      end

      def finish_with_summary(message, errors:)
        errors.positive? ? warn(message) : succeed(message)
      end

      # member アクション（1レコード単位で実行するアクション）の`handle(**args)`に渡ってくる
      # argsの`fields`から対象のYtmusicAlbumを解決する。呼び出し側では
      # `args[:models]&.first || ytmusic_album_from_fields(args)` の形で使う想定
      # （`args[:models]`にレコードが積まれていればそちらを優先する）。
      def ytmusic_album_from_fields(args)
        fields = args.values_at(:fields).first || args[:fields]
        resource_ids = fields&.dig('admin_resource_ids') || fields&.[]('admin_resource_ids')
        return if resource_ids.blank?

        YtmusicAlbum.find(Array(resource_ids).first)
      end

      def line_music_album_from_fields(args)
        fields = args.values_at(:fields).first || args[:fields]
        resource_ids = fields&.dig('admin_resource_ids') || fields&.[]('admin_resource_ids')
        return if resource_ids.blank?

        LineMusicAlbum.unscoped.find(Array(resource_ids).first)
      end
    end

    module TargetCountPreview
      def preview
        target_scope.count
      end

      def preview_partial
        'admin/actions/target_count_preview'
      end

      def runnable?(target_count)
        target_count.to_i.positive?
      end

      def run_label(target_count)
        I18n.t(
          "admin.actions.#{action_locale_key}.run_label",
          count: format_target_count(target_count)
        )
      end

      def confirmation(target_count)
        I18n.t(
          "admin.actions.#{action_locale_key}.confirmation",
          count: format_target_count(target_count)
        )
      end

      private

      def action_locale_key
        name.demodulize.underscore
      end

      def format_target_count(target_count)
        target_count.to_i.to_fs(:delimited)
      end
    end

    # 保存済みの行をまとめて上書きするか、保存済みの行や紐づけを消すアクション。
    # 足りない分を足すだけの取得まで危険と示すと、本当に注意が要る操作が埋もれるため、ここに絞る。
    module OverwritesExistingData
      def dangerous?
        true
      end
    end

    class BulkRetrieval < BaseAction
      self.action_name = '一括取得'

      def handle(**_args)
        progress_callback = progress_recorder&.method(:update_step)
        progress_recorder&.start_bulk

        # Spotify の待機期限は他サービスに影響しない。一括取得では短い429でも待たない。
        skip_reason = Spotify::CatalogQuota.new.blocked_message
        unless skip_reason
          spotify = SpotifyClient::Album.fetch_touhou_albums(progress_callback:, max_retry_after: 0)
          return error(spotify.message) if spotify.failed? && !spotify.limited?

          skip_reason = spotify.message if spotify.limited?
        end
        progress_recorder&.bulk&.skip_spotify(skip_reason) if skip_reason

        Admin::ActionProgress.advance(message: 'Apple Music アルバムとトラックを取得しています')

        AppleMusicTrack.fetch_tracks_and_albums(progress_callback:)
        Admin::ActionProgress.advance(message: 'YouTube Music アルバムを取得しています')

        YtmusicAlbum.fetch_albums(progress_callback:)
        Admin::ActionProgress.advance(message: 'YouTube Music トラックを取得しています')

        YtmusicTrack.fetch_tracks(progress_callback:)
        Admin::ActionProgress.advance(message: 'LINE MUSIC アルバムを取得しています')

        LineMusicAlbum.fetch_albums(progress_callback:)
        Admin::ActionProgress.advance(message: 'LINE MUSIC トラックを取得しています')

        LineMusicTrack.fetch_tracks(progress_callback:)
        Admin::ActionProgress.advance(message: 'サークルを設定しています')

        CircleAssignmentService.new.assign_missing(progress_callback:)
        Admin::ActionProgress.advance(message: 'YouTube Music の配信日を取得しています')

        result = FetchYtmusicDistributionDates.collect(progress_callback)
        Admin::ActionProgress.advance(message: '一括取得が完了しました')

        message = "一括取得が完了しました\nYouTube Music #{FetchYtmusicDistributionDates.summary(result)}"
        return warn("#{message}\nSpotify の取得をスキップしました。\n#{skip_reason}") if skip_reason

        message << "\n#{spotify.message}" unless spotify.success?
        finish_with_summary(message, errors: result[:target_count] - result[:updated] + spotify.failures.size)
      end
    end

    class ChangeTouhouFlag < BaseAction
      self.action_name = '東方フラグを変更'

      def handle(_args)
        total_count = Track.count + Album.count
        Admin::ActionProgress.start(total: total_count, message: '楽曲の東方フラグを再判定しています')

        count = TouhouFlagUpdate.call do |jan, by|
          Admin::ActionProgress.advance(message: "アルバムと楽曲を処理しています: #{jan}", by:)
        end

        succeed "東方フラグを#{count}件変更しました"
      end
    end

    class ExportMissingOriginalSongsTracks < BaseAction
      self.action_name = '原曲未設定の楽曲一覧をエクスポート'

      def handle(_args)
        export_path = Rails.root.join('tmp/admin_exports/missing_original_songs_tracks.tsv')
        ExportFile.tsv(export_path) do |csv|
          csv << %w[jan_code isrc circle_name album_name track_name original_songs original_song_codes]
          Track.includes(:spotify_tracks, :apple_music_tracks, :original_songs).missing_original_songs.order(jan_code: :desc).order(isrc: :asc).each do |track|
            csv << [
              track.jan_code,
              track.isrc,
              track.circle_name,
              track.display_album_name,
              track.display_name,
              track.original_songs.map(&:title).join('/'),
              OriginalSongTsvImport.export_codes(track.original_songs)
            ]
          end
        end

        succeed "TSVを作成しました: #{export_path.relative_path_from(Rails.root)}"
      end
    end

    class AutoAssignOriginalSongs < BaseAction
      self.action_name = '一致するアルバムから原曲を自動紐づけ'

      class << self
        def preview
          OriginalSongAssignments::Transfer.new.plan
        end

        def preview_partial
          'admin/actions/auto_assign_original_songs_preview'
        end

        def runnable?(plan)
          plan&.assignments&.any?
        end

        def uses_external_api?
          false
        end

        def run_label(plan)
          I18n.t('admin.actions.auto_assign_original_songs.run_label', count: plan.assignments.size)
        end

        def confirmation(plan)
          I18n.t(
            'admin.actions.auto_assign_original_songs.confirmation',
            tracks: plan.assignments.size,
            links: plan.links_to_add
          )
        end
      end

      def handle(_args)
        result = OriginalSongAssignments::Transfer.new.apply!(
          progress_callback: lambda do |current:, total:, message: nil, reset: false|
            record_progress(
              current:,
              total:,
              message: message || '原曲の自動紐づけを開始しています',
              reset:
            )
          end
        )
        message = "自動紐づけ完了: #{result.assigned_tracks}曲、#{result.created_links}件の原曲リンクを追加しました"
        result.assigned_tracks.positive? ? succeed(message) : warn(message)
      end
    end

    class FetchAppleMusicAlbum < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Apple Musicアルバムを取得'

      def handle(_args)
        master_artist_count = MasterArtist.apple_music.count
        Admin::ActionProgress.start(total: master_artist_count, message: 'Apple Musicアーティストを取得しています')
        processed_count = 0

        MasterArtist.apple_music.find_in_batches(batch_size: 25) do |master_artists|
          AppleMusicClient::Artist.fetch(master_artists.map(&:key))
          processed_count += master_artists.size
          Admin::ActionProgress.update(
            current: processed_count,
            total: master_artist_count,
            message: "Apple Musicアーティストを処理しています: #{processed_count}/#{master_artist_count}"
          )
        end

        AppleMusicClient::Artist.fetch_from_albums
        am_artist_ids = AppleMusicArtist.pluck(:apple_music_id)
        Admin::ActionProgress.start(total: am_artist_ids.size, message: 'Apple Musicアルバムを取得しています')
        am_artist_ids.each do |am_artist_id|
          AppleMusicClient::Album.fetch_artists_albums(am_artist_id)
          Admin::ActionProgress.advance(message: "Apple MusicアーティストIDを処理しています: #{am_artist_id}")
        end

        succeed 'Done!'
      end
    end

    class FetchAppleMusicAlbumById < BaseAction
      self.action_name = 'Apple MusicアルバムIDから取得'

      def handle(**args)
        field = args.values_at(:fields).first
        album_id = field['album_id']
        return error('アルバムIDを入力してください') if album_id.blank?

        begin
          am_album = AppleMusic::Album.find(album_id)
          return error('アルバムが見つかりませんでした') if am_album.nil?
        rescue AppleMusic::ApiError
          return error('アルバムが見つかりませんでした')
        end

        apple_music_album = AppleMusicAlbum.save_album(am_album, expected_id: album_id)
        return error('アルバムを保存できません。ID・JAN・レーベルを確認してください') unless apple_music_album

        AppleMusicClient::Track.fetch_album_tracks(apple_music_album)

        succeed 'アルバム情報とトラックの取得が完了しました'
      end
    end

    class FetchAppleMusicTrack < BaseAction
      self.action_name = 'Apple Music トラックを取得'

      def handle(_args)
        total_count = AppleMusicAlbum.selected.count
        Admin::ActionProgress.start(total: total_count, message: 'Apple Musicアルバムのトラックを取得しています')

        AppleMusicAlbum.selected.find_each do |apple_music_album|
          AppleMusicClient::Track.fetch_album_tracks(apple_music_album)
          Admin::ActionProgress.advance(message: "アルバムを処理しています: #{apple_music_album.name}")
        end

        succeed 'Done!'
      end
    end

    class FetchMissingAppleMusicAlbumsByIsrc < BaseAction
      extend TargetCountPreview

      self.action_name = 'Apple Musicにないアルバムを探す'

      class << self
        def target_scope
          Track.missing_apple_music_tracks
        end
      end

      def handle(_args)
        missing_tracks = self.class.target_scope
        total_count = missing_tracks.count
        stats = {
          target_tracks: total_count,
          acquired_tracks: 0,
          not_found_tracks: 0,
          errors: 0,
          acquired_examples: [],
          not_found_examples: [],
          error_examples: []
        }
        Admin::ActionProgress.start(total: total_count, message: 'Apple Music未取得楽曲をISRCから取得しています')

        missing_tracks.find_each.with_index(1) do |track, index|
          Admin::ActionProgress.update(
            current: index - 1,
            total: total_count,
            message: "Apple Music: #{index}/#{total_count} #{track_display_name(track)} を処理中"
          )

          begin
            AppleMusicClient::Track.fetch_tracks_by_isrc(track.isrc)
            if Track.missing_apple_music_tracks.exists?(id: track.id)
              stats[:not_found_tracks] += 1
              append_example(stats, :not_found_examples, track_display_name(track))
              outcome = '未検出'
            else
              track.reload
              stats[:acquired_tracks] += 1
              append_example(stats, :acquired_examples, track_display_name(track))
              outcome = '取得成功'
            end
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: "Apple Music: #{index}/#{total_count} #{track_display_name(track)} #{outcome} " \
                       "(累計 取得#{stats[:acquired_tracks]}件 / 未検出#{stats[:not_found_tracks]}件 / エラー#{stats[:errors]}件)"
            )
          rescue *SpotifyRetry::RATE_LIMIT_ERRORS
            raise
          rescue StandardError => e
            stats[:errors] += 1
            append_example(stats, :error_examples, "#{track_display_name(track)}: #{e.class}")
            Rails.logger.error("[Admin::Actions] Apple Music missing track fetch failed for ISRC #{track.isrc}: #{e.class} - #{e.message}")
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: "Apple Music: #{index}/#{total_count} #{track_display_name(track)} エラー (#{e.class})"
            )
          end
        end

        message = [
          'Apple Music未取得楽曲',
          "- 対象: #{stats[:target_tracks]}件",
          "- 取得: #{stats[:acquired_tracks]}件",
          "- 未検出: #{stats[:not_found_tracks]}件",
          "- エラー: #{stats[:errors]}件",
          *fetch_summary_example_lines(stats)
        ].join("\n")
        finish_with_summary(message, errors: stats[:errors])
      end
    end

    class FetchAppleMusicVariousArtistsAlbum < BaseAction
      self.action_name = 'Apple Music Various Artistsアルバムを取得'

      def handle(_args)
        album_ids = AppleMusicAlbum::VARIOUS_ARTISTS_ALBUMS_IDS
        Admin::ActionProgress.start(total: album_ids.size, message: 'Various Artistsアルバムを取得しています')

        album_ids.each do |album_id|
          apple_music_album = AppleMusicClient::Album.fetch(album_id)
          AppleMusicClient::Track.fetch_album_tracks(apple_music_album) if apple_music_album
          Admin::ActionProgress.advance(message: "アルバムを処理しています: #{album_id}")
        end

        succeed 'Done!'
      end
    end

    class FetchLineMusicAlbum < BaseAction
      self.action_name = 'LINE MUSIC アルバムを取得'

      def handle(_args)
        LineMusicAlbum.fetch_albums(progress_callback: method(:record_progress))

        succeed 'Done!'
      end
    end

    class DetectLineMusicAlbumReplacement < BaseAction
      self.action_name = 'LINE MUSIC差し替え候補を検出'

      class << self
        def preview(record:)
          return if record.blank?

          LineMusicAlbumReplacementDetector.new(line_music_album: record).prepare
        end

        def preview_partial
          'admin/actions/line_music_album_replacement_detection_preview'
        end

        def runnable?(plan)
          plan&.ready?
        end

        def run_label(plan)
          I18n.t('admin.actions.detect_line_music_album_replacement.run_label', count: plan&.candidate_count.to_i)
        end

        def confirmation(plan)
          I18n.t('admin.actions.detect_line_music_album_replacement.confirmation', count: plan&.candidate_count.to_i)
        end
      end

      def handle(**args)
        line_music_album = args[:models]&.first || line_music_album_from_fields(args)
        return error('対象のLINE MUSICアルバムが見つかりません。') if line_music_album.blank?

        result = LineMusicAlbumReplacementDetector.new(line_music_album:).detect!
        if result.candidate_count.positive?
          succeed "差し替え候補を#{result.candidate_count}件保存しました: #{result.candidate_ids.join(', ')}"
        else
          warn '新しい差し替え候補は見つかりませんでした。'
        end
      end
    end

    class DetectLineMusicAlbumReplacements < BaseAction
      extend TargetCountPreview

      self.action_name = 'LINE MUSIC差し替え候補を一括検出'

      class << self
        def target_scope
          LineMusicAlbum.unscoped.where.not(line_music_id: nil)
        end
      end

      def handle(**_args)
        albums = self.class.target_scope
        total = albums.count
        detected_count = 0
        error_count = 0
        Admin::ActionProgress.start(total:, message: 'LINE MUSIC差し替え候補を検出しています')

        albums.find_each.with_index(1) do |line_music_album, index|
          result = LineMusicAlbumReplacementDetector.new(line_music_album:).detect!
          detected_count += result.candidate_count
        rescue StandardError => e
          error_count += 1
          Rails.logger.error "LINE MUSIC差し替え候補の検出に失敗しました: #{line_music_album.line_music_id} - #{e.class}: #{e.message}"
        ensure
          Admin::ActionProgress.update(
            current: index,
            total:,
            message: "LINE MUSIC差し替え候補を検出しています: #{index}/#{total}"
          )
        end

        message = "検出完了: 候補#{detected_count}件"
        message = "#{message}, エラー#{error_count}件" if error_count.positive?
        error_count.positive? ? warn(message) : succeed(message)
      end
    end

    class ReviewStreamingAlbum < BaseAction
      extend OverwritesExistingData

      class << self
        def field_preview? = true
        def uses_external_api? = false
        def preview_partial = 'admin/actions/streaming_album_review_preview'
        def runnable?(review) = review&.ready?

        def preview(fields:, record:)
          StreamingAlbumReview.new(record, fields) if record&.album
        end

        def confirmation(review)
          I18n.t('admin.actions.review_streaming_album.confirmation', jan: review.jan_code) if review&.ready?
        end
      end

      def handle(models:, fields:, action_run_id:, **)
        review = self.class.preview(fields:, record: models.first)
        return error(I18n.t('admin.actions.review_streaming_album.no_targets')) unless review

        review.apply!(expected: fields[:expected], action_run_id:)
        succeed I18n.t('admin.actions.review_streaming_album.success', jan: review.jan_code)
      rescue StreamingAlbumSelection::Conflict => e
        error(e.message)
      end
    end

    class ReplaceLineMusicAlbum < BaseAction
      extend OverwritesExistingData

      self.action_name = 'LINE MUSICアルバムを差し替え'

      class << self
        def field_preview?
          true
        end

        def preview(fields:, record:)
          return LineMusicAlbumReplacement::Plan.new(record, nil, [], [], nil, nil, {}, {}, {}, ['対象のLINE MUSICアルバムが見つかりません。']) if record.blank?

          LineMusicAlbumReplacement.new(
            line_music_album: record,
            new_line_music_id: fields[:new_line_music_id] || fields['new_line_music_id'],
            new_url: fields[:new_url] || fields['new_url'],
            expected_old_line_music_id: fields[:expected_old_line_music_id] || fields['expected_old_line_music_id']
          ).prepare
        end

        def preview_partial
          'admin/actions/line_music_album_replacement_preview'
        end

        def runnable?(plan)
          plan&.ready?
        end

        def run_label(plan)
          return I18n.t('admin.actions.replace_line_music_album.run_label') if plan.blank?

          I18n.t(
            'admin.actions.replace_line_music_album.run_label',
            created: plan.diff.fetch('created', 0),
            updated: plan.diff.fetch('updated', 0),
            removed: plan.diff.fetch('removed', 0)
          )
        end

        def confirmation(plan)
          return I18n.t('admin.actions.replace_line_music_album.confirmation') if plan.blank?

          I18n.t(
            'admin.actions.replace_line_music_album.confirmation',
            old_id: plan.old_line_music_id,
            new_id: plan.new_line_music_id,
            removed: plan.diff.fetch('removed', 0)
          )
        end
      end

      def handle(**args)
        line_music_album = args[:models]&.first || line_music_album_from_fields(args)
        fields = args[:fields] || {}
        return error('対象のLINE MUSICアルバムが見つかりません。') if line_music_album.blank?

        result = LineMusicAlbumReplacement.new(
          line_music_album:,
          new_line_music_id: fields[:new_line_music_id] || fields['new_line_music_id'],
          new_url: fields[:new_url] || fields['new_url'],
          expected_old_line_music_id: fields[:expected_old_line_music_id] || fields['expected_old_line_music_id']
        ).apply!(action_run_id: args[:action_run_id])

        replacement_message =
          "LINE MUSICアルバムを差し替えました: #{result.old_line_music_id} -> #{result.new_line_music_id} " \
          "（楽曲 更新#{result.updated_count}件 / 追加#{result.created_count}件 / 削除#{result.removed_count}件）"

        begin
          export_result = LineMusicAlbumAlgoliaExporter.new(line_music_album:).export!
          succeed(
            "#{replacement_message} Algolia向けJSONを出力しました: " \
            "#{export_result.path.relative_path_from(Rails.root)}"
          )
        rescue LineMusicAlbumAlgoliaExporter::Error => e
          Rails.logger.error("LINE MUSIC差し替え後のAlgolia出力に失敗しました: #{e.class} - #{e.message}")
          succeed(replacement_message)
          warn "アルバムの差し替えは完了しましたが、Algolia向けJSONの出力に失敗しました: #{e.message}"
        end
      rescue LineMusicAlbumReplacement::Error => e
        error(e.message)
      end
    end

    class FetchLineMusicTrack < BaseAction
      self.action_name = 'LINE MUSIC トラックを取得'

      def handle(_args)
        LineMusicTrack.fetch_tracks(progress_callback: method(:record_progress))

        succeed 'Done!'
      end
    end

    class FetchMissingLineMusicTracks < BaseAction
      extend TargetCountPreview

      self.action_name = 'LINE MUSIC未取得楽曲だけ取得'

      class << self
        def target_scope
          missing_track_album_scope(Track.missing_line_music_tracks, :line_music_album)
        end
      end

      def handle(_args)
        stats = fetch_missing_tracks_by_album(
          service_name: 'LINE MUSIC',
          track_scope: Track.missing_line_music_tracks,
          album_association: :line_music_album,
          target_association: :line_music_tracks,
          includes: [:line_music_album, { spotify_album: :spotify_tracks }, { apple_music_album: :apple_music_tracks }]
        ) do |album|
          LineMusicTrack.process_album(album)
        end

        finish_with_summary(album_fetch_summary('LINE MUSIC', stats), errors: stats[:errors])
      end
    end

    class FetchMissingSpotifyAlbumByAppleMusicJan < BaseAction
      self.action_name = 'Apple Music JANでSpotifyアルバムを補完'

      def handle(_args)
        progress_callback = lambda do |result, album|
          next unless (result[:processed] % 5).zero? || result[:processed] == result[:total] || result[:rate_limited]

          inform "Spotify JAN補完: #{result[:processed]}/#{result[:total]} JAN #{album.jan_code}"
        end

        result = SpotifyClient::Album.fetch_missing_albums_by_apple_music_jan(progress_callback:)

        message = "処理完了: 作成#{result[:created]}件, スキップ#{result[:skipped]}件, 未検出#{result[:missing]}件, エラー#{result[:errors]}件"
        if result[:rate_limited]
          retry_after = result[:retry_after].presence || '不明'
          message = "#{message}, レート制限で中断(Retry-After: #{retry_after}秒)"
        end

        succeed message
      end
    end

    class FetchSpotifyAlbum < BaseAction
      self.action_name = 'Spotify アルバムを取得'

      def handle(_args)
        result = SpotifyClient::Album.fetch_touhou_albums(progress_callback: method(:record_progress))
        return error(result.message) if result.failed?

        finish_with_summary(result.message, errors: result.failures.size)
      end
    end

    class FetchMissingSpotifyTracks < BaseAction
      extend TargetCountPreview

      self.action_name = 'Spotify未取得楽曲だけ取得'

      class << self
        def target_scope
          SpotifyAlbum
            .unscoped
            .active
            .joins(:album)
            .where(albums: { jan_code: Track.missing_spotify_tracks.select(:jan_code) })
        end
      end

      def handle(_args)
        stats = {
          target_albums: 0,
          acquired_tracks: 0,
          completed_albums: 0,
          partial_albums: 0,
          not_found_albums: 0,
          errors: 0,
          acquired_examples: [],
          not_found_examples: [],
          partial_examples: [],
          error_examples: []
        }
        spotify_albums = self.class.target_scope
                             .includes(:album, :spotify_tracks)
                             .distinct
        total_count = spotify_albums.count
        stats[:target_albums] = total_count
        Admin::ActionProgress.start(total: total_count, message: 'Spotify未取得楽曲を取得しています')

        spotify_albums.find_each.with_index(1) do |spotify_album, index|
          before_count = missing_track_count(spotify_album.album, :spotify_tracks)
          Admin::ActionProgress.update(
            current: index - 1,
            total: total_count,
            message: "Spotify: #{index}/#{total_count} #{album_display_name(spotify_album.album)} を処理中 " \
                     "(未取得#{before_count}件: #{missing_track_examples(spotify_album.album, :spotify_tracks)})"
          )

          begin
            SpotifyClient::Album.fetch_and_process_album(spotify_album.spotify_id)
            after_count = missing_track_count(spotify_album.album, :spotify_tracks)
            record_album_fetch_outcome(stats, album: spotify_album.album, before_count:, after_count:, target_association: :spotify_tracks)
            progress_context = {
              service_name: 'Spotify',
              index:,
              total_count:,
              album: spotify_album.album,
              before_count:,
              after_count:,
              stats:
            }
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: album_fetch_progress_message(progress_context)
            )
          rescue *SpotifyRetry::RATE_LIMIT_ERRORS, Spotify::CatalogQuota::Blocked
            raise
          rescue StandardError => e
            stats[:errors] += 1
            append_example(stats, :error_examples, "#{album_display_name(spotify_album.album)}: #{e.class}")
            Rails.logger.error("[Admin::Actions] Spotify missing track fetch failed for JAN #{spotify_album.jan_code}: #{e.class} - #{e.message}")
            Admin::ActionProgress.update(
              current: index,
              total: total_count,
              message: "Spotify: #{index}/#{total_count} #{album_display_name(spotify_album.album)} エラー (#{e.class})"
            )
          end
        end

        finish_with_summary(album_fetch_summary('Spotify', stats), errors: stats[:errors])
      end
    end

    class FetchSpotifyAudioFeatures < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Spotify オーディオ特性を取得'

      def handle(_args)
        count = 0
        tracks = StreamingService.find!(:spotify).current_tracks
        max_count = tracks.count
        inform "Spotify 楽曲: #{count}/#{max_count} Progress: #{progress_percent(count, max_count)}%"
        tracks.eager_load(:album, :spotify_album, :track).find_in_batches(batch_size: 100) do |spotify_tracks|
          SpotifyRetry.with_retry(source: 'Admin::Actions::FetchSpotifyAudioFeatures') do |attempt, exception|
            warn "try #{attempt} failed with exception: #{exception}" if attempt.positive?

            SpotifyClient::AudioFeatures.fetch_by_spotify_tracks(spotify_tracks)
          end
          count += spotify_tracks.size
          inform "Spotify 楽曲: #{count}/#{max_count} Progress: #{progress_percent(count, max_count)}%"
          sleep 0.5
        end

        succeed 'Done!'
      end
    end

    class FetchMissingSpotifyAudioFeatures < BaseAction
      extend TargetCountPreview

      self.action_name = 'Spotify未取得オーディオ特性だけ取得'

      class << self
        def target_scope
          StreamingService.find!(:spotify).current_tracks.where.missing(:spotify_track_audio_feature)
        end
      end

      def handle(_args)
        count = 0
        stats = {
          target_tracks: 0,
          acquired_tracks: 0,
          not_found_tracks: 0,
          errors: 0,
          acquired_examples: [],
          not_found_examples: [],
          error_examples: []
        }
        spotify_tracks = self.class.target_scope.includes(:album, :spotify_album, :track)
        total_count = spotify_tracks.count
        stats[:target_tracks] = total_count
        inform "Spotify オーディオ特性未取得楽曲: #{count}/#{total_count} Progress: #{progress_percent(count, total_count)}%"

        spotify_tracks.find_in_batches(batch_size: 100) do |batch|
          inform "Spotify オーディオ特性取得中: #{batch.first&.album&.spotify_album_name || batch.first&.spotify_album&.name || 'アルバム名未取得'} / " \
                 "#{batch.first(3).map { |spotify_track| spotify_track_display_name(spotify_track) }.join(', ')}"
          begin
            SpotifyRetry.with_retry(source: 'Admin::Actions::FetchMissingSpotifyAudioFeatures') do |attempt, exception|
              warn "try #{attempt} failed with exception: #{exception}" if attempt.positive?

              SpotifyClient::AudioFeatures.fetch_by_spotify_tracks(batch)
            end
            batch.each do |spotify_track|
              if SpotifyTrackAudioFeature.unscoped.exists?(spotify_track_id: spotify_track.id)
                stats[:acquired_tracks] += 1
                append_example(stats, :acquired_examples, spotify_track_display_name(spotify_track))
              else
                stats[:not_found_tracks] += 1
                append_example(stats, :not_found_examples, spotify_track_display_name(spotify_track))
              end
            end
          rescue *SpotifyRetry::RATE_LIMIT_ERRORS, Spotify::CatalogQuota::Blocked
            raise
          rescue StandardError => e
            stats[:errors] += batch.size
            append_example(stats, :error_examples, "#{spotify_track_display_name(batch.first)}: #{e.class}") if batch.first
            Rails.logger.error("[Admin::Actions] Spotify audio features fetch failed: #{e.class} - #{e.message}")
          end
          count += batch.size
          inform "Spotify オーディオ特性未取得楽曲: #{count}/#{total_count} Progress: #{progress_percent(count, total_count)}% " \
                 "(取得#{stats[:acquired_tracks]}件 / 未検出#{stats[:not_found_tracks]}件 / エラー#{stats[:errors]}件)"
          sleep 0.5
        end

        message = [
          'Spotify未取得オーディオ特性',
          "- 対象: #{stats[:target_tracks]}件",
          "- 取得: #{stats[:acquired_tracks]}件",
          "- 未検出: #{stats[:not_found_tracks]}件",
          "- エラー: #{stats[:errors]}件",
          *fetch_summary_example_lines(stats)
        ].join("\n")
        finish_with_summary(message, errors: stats[:errors])
      end
    end

    class FetchYtmusicAlbum < BaseAction
      self.action_name = 'YouTube Music アルバムを取得'

      def handle(_args)
        stats = YtmusicAlbum.fetch_albums(progress_callback: method(:record_progress))
        message = [
          'YouTube Musicアルバム取得',
          "- 対象: #{stats[:target_albums]}件",
          "- 取得: #{stats[:acquired_albums]}件",
          "- 未検出: #{stats[:not_found_albums]}件",
          "- エラー: #{stats[:errors]}件"
        ]
        if stats[:error_examples].present?
          message << '- エラー一覧:'
          message.concat(stats[:error_examples].map { |example| "  - #{example}" })
        end

        finish_with_summary(message.join("\n"), errors: stats[:errors])
      end
    end

    class FetchYtmusicDistributionDates < BaseAction
      self.action_name = 'YouTube Music配信日を取得'

      def self.collect(progress_callback)
        DistributionDate::YtmusicCollector.new(apply: true, out: StringIO.new, progress_callback:).run
      end

      def self.summary(result)
        "配信日取得完了: 対象 #{result[:target_count]}件 / 更新 #{result[:updated]}件 / " \
          "配信日算出失敗 #{result[:failed]}件 / 縮退残存 #{result[:degraded].to_i}件 / " \
          "未検出 #{result[:not_found]}件 / エラー #{result[:error]}件 / " \
          "取得動画数 #{result[:fetched_videos]}件"
      end

      def handle(_args)
        result = self.class.collect(method(:record_progress))
        finish_with_summary(self.class.summary(result), errors: result[:error] + result[:failed])
      end
    end

    class FetchYtmusicTrack < BaseAction
      self.action_name = 'YouTube Music トラックを取得'

      def handle(_args)
        YtmusicTrack.fetch_tracks(progress_callback: method(:record_progress))

        succeed 'Done!'
      end
    end

    class RepairYtmusicVideos < BaseAction
      self.action_name = 'YouTube Music の動画情報を修復'

      def handle(fields:, **)
        repair = YtmusicVideoRepair.new(fields.fetch(:jans))
        return repair.preview unless fields[:apply]

        count = repair.apply!(fields.fetch(:confirm))
        succeed "#{count}曲の動画と配信日情報を更新しました"
      end
    end

    class RepairYtmusicMultidisc < BaseAction
      self.action_name = 'YouTube Music 複数枚組の曲順を修復'

      def handle(fields:, **)
        repair = YtmusicMultidiscRepair.new(fields.fetch(:jans))
        return repair.preview unless fields[:apply]

        count = repair.apply!(fields.fetch(:confirm))
        succeed "#{count}曲の動画と配信日情報を更新しました"
      end
    end

    class FetchMissingYtmusicTracks < BaseAction
      extend TargetCountPreview

      self.action_name = 'YouTube Music未取得楽曲だけ取得'

      class << self
        def target_scope
          missing_track_album_scope(Track.missing_ytmusic_tracks, :ytmusic_album)
        end
      end

      def handle(_args)
        stats = fetch_missing_tracks_by_album(
          service_name: 'YouTube Music',
          track_scope: Track.missing_ytmusic_tracks,
          album_association: :ytmusic_album,
          target_association: :ytmusic_tracks,
          includes: [:ytmusic_album, { spotify_album: :spotify_tracks }, { apple_music_album: :apple_music_tracks }]
        ) do |album|
          YtmusicTrack.process_album(album)
        end

        finish_with_summary(album_fetch_summary('YouTube Music', stats), errors: stats[:errors])
      end
    end

    class ImportTracksWithOriginalSongs < BaseAction
      extend OverwritesExistingData

      self.action_name = 'TSVファイルから楽曲と原曲の関連付けをインポート'

      def handle(**args)
        tsv_file = args.fetch(:fields, {})['tsv_file']
        return error('TSVファイルを指定してください。') unless tsv_file.respond_to?(:path)

        Admin::ActionProgress.start(total: 0, message: 'TSVの内容を検証しています')
        result = OriginalSongTsvImport.from_file(tsv_file.path) do |current, total|
          Admin::ActionProgress.update(current:, total:, message: '検証済みの原曲紐づけを反映しています')
        end
        succeed(result.message)
      rescue OriginalSongTsvImport::InvalidInput, SystemCallError => e
        error(e.message)
      end
    end

    class ProcessLineMusicJanToAlbumIds < BaseAction
      extend OverwritesExistingData

      self.action_name = 'JAN_TO_ALBUM_IDS を処理'

      def handle(_args)
        created_count = 0
        updated_count = 0
        skipped_count = 0
        error_count = 0
        missing_count = 0

        Admin::ActionProgress.start(
          total: LineMusicAlbum::JAN_TO_ALBUM_IDS.size,
          message: 'JAN_TO_ALBUM_IDS を処理しています'
        )

        LineMusicAlbum::JAN_TO_ALBUM_IDS.each do |jan_code, line_music_album_id|
          album = Album.find_by(jan_code:)

          if album.nil?
            missing_count += 1
            Rails.logger.warn "JAN: #{jan_code} のアルバムが見つかりません"
            Admin::ActionProgress.advance(message: "JANを処理しています: #{jan_code}")
            next
          end

          line_music_album = LineMusicAlbum.find_by(line_music_id: line_music_album_id)

          if line_music_album.nil? || line_music_album.album_id != album.id
            begin
              lm_album = LineMusicAlbum.with_retry(max_attempts: 3) do
                LineMusic::Album.find(line_music_album_id)
              end

              if lm_album.blank?
                error_count += 1
                Rails.logger.warn "エラー: JAN #{jan_code} - LINE MUSIC アルバムが見つかりません: #{line_music_album_id}"
                Admin::ActionProgress.advance(message: "JANを処理しています: #{jan_code}")
                next
              end

              saved_line_music_album = LineMusicAlbum.save_album(album.id, lm_album)
              if saved_line_music_album.blank?
                error_count += 1
                Rails.logger.warn "エラー: JAN #{jan_code} - LINE MUSIC アルバム情報が不完全なため保存をスキップしました: #{line_music_album_id}"
                Admin::ActionProgress.advance(message: "JANを処理しています: #{jan_code}")
                next
              end

              if line_music_album.nil?
                created_count += 1
                Rails.logger.info "作成: JAN #{jan_code} → LINE MUSIC ID #{line_music_album_id}"
              else
                updated_count += 1
                Rails.logger.info "更新: JAN #{jan_code} → LINE MUSIC ID #{line_music_album_id}"
              end
            rescue StandardError => e
              error_count += 1
              Rails.logger.error "エラー: JAN #{jan_code} - #{e.class}: #{e.message}"
            end
          else
            skipped_count += 1
          end
          Admin::ActionProgress.advance(message: "JANを処理しています: #{jan_code}")
        end

        succeed "処理完了: 作成#{created_count}件, 更新#{updated_count}件, スキップ#{skipped_count}件, エラー#{error_count}件, 未検出#{missing_count}件"
      end
    end

    class ProcessYtmusicJanToAlbumBrowseIds < BaseAction
      self.action_name = 'JAN_TO_ALBUM_BROWSE_IDS を処理'

      def handle(_args)
        result = YtmusicAlbum.process_jan_to_album_browse_ids

        succeed "処理完了: 作成#{result[:created]}件, スキップ#{result[:skipped]}件, エラー#{result[:errors]}件, 未検出#{result[:missing]}件"
      end
    end

    class SetCircles < BaseAction
      self.action_name = 'サークルを設定'

      def handle(_args)
        result = CircleAssignmentService.new.assign_missing(progress_callback: method(:record_progress))
        message = "処理完了: 対象#{result[:processed]}件、設定#{result[:assigned]}件、未設定#{result[:unassigned]}件"

        if result[:unassigned].positive?
          warn "#{message}。未設定アルバムは、配信サービスのアーティスト名またはJAN対応表を確認してください。"
        else
          succeed message
        end
      end
    end

    class UpdateAllYtmusicAlbumPayloads < BaseAction
      extend OverwritesExistingData

      self.action_name = 'すべてのYouTube Music アルバムのペイロードを更新'

      def handle(_args)
        total_count = YtmusicAlbum.selected.count
        success_count = 0
        error_count = 0
        errors = []
        mutex = Mutex.new

        Admin::ActionProgress.start(total: total_count, message: 'YouTube Musicアルバムのペイロードを更新しています')
        inform "#{total_count}件のアルバムのペイロード更新を開始します...(3並列で実行)"

        processed = 0
        progress = Admin::ActionProgress.current

        YtmusicAlbum.selected.find_in_batches(batch_size: 100) do |batch|
          ParallelRunner.each(batch, mode: :threads, workers: 3) do |ytmusic_album|
            current_index = nil
            mutex.synchronize do
              processed += 1
              current_index = processed
            end

            Rails.logger.info "YouTube Music アルバムのペイロードを更新 (#{current_index}/#{total_count}): #{ytmusic_album.browse_id}"

            album = YtMusic::Album.find(ytmusic_album.browse_id)

            if album.nil?
              mutex.synchronize do
                error_count += 1
                errors << "#{ytmusic_album.name}: YouTube Musicからアルバム情報を取得できませんでした"
              end
              next
            end

            url = "https://music.youtube.com/browse/#{ytmusic_album.browse_id}"
            unless ytmusic_album.update_album(album, url)
              mutex.synchronize do
                error_count += 1
                errors << "#{ytmusic_album.name}: 縮退レスポンスのためスキップしました"
              end
              next
            end

            mutex.synchronize { success_count += 1 }
            Rails.logger.info "ペイロード更新成功: #{album.title}"

            sleep 0.5
          rescue StandardError => e
            mutex.synchronize do
              error_count += 1
              errors << "#{ytmusic_album.name}: #{e.message}"
            end
            Rails.logger.error "ペイロード更新エラー: #{e.class} - #{e.message}"
          ensure
            progress&.update(
              current: current_index,
              total: total_count,
              message: "YouTube Music アルバムを処理しています: #{current_index}/#{total_count} #{ytmusic_album.name}"
            )
          end
        end

        message = "更新完了: 成功 #{success_count}件 / エラー #{error_count}件 / 合計 #{total_count}件"

        if error_count.positive?
          message += "\n\nエラー詳細:\n"
          errors.first(10).each do |error_msg|
            message += "• #{error_msg}\n"
          end
          message += "...他#{errors.size - 10}件のエラー" if errors.size > 10
        end

        if error_count.zero?
          succeed message
        elsif success_count.positive?
          warn message
        else
          error message
        end
      end
    end

    class UpdateAppleMusicAlbum < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Apple Music アルバムを更新'

      def handle(_args)
        count = 0
        total_count = AppleMusicAlbum.selected.count
        Admin::ActionProgress.start(total: total_count, message: 'Apple Musicアルバムを更新しています')

        AppleMusicAlbum.selected.eager_load(:album).find_in_batches(batch_size: 20) do |apple_music_albums|
          AppleMusicClient::Album.update_albums(apple_music_albums)
          count += apple_music_albums.size
          Admin::ActionProgress.update(
            current: count,
            total: total_count,
            message: "Apple Musicアルバムを更新しています: #{count}/#{total_count}"
          )
          sleep 0.5
        end

        succeed 'Done!'
      end
    end

    class UpdateAppleMusicTrack < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Apple Music トラックを更新'

      def handle(_args)
        count = 0
        tracks = StreamingService.find!(:apple_music).current_tracks
        total_count = tracks.count
        Admin::ActionProgress.start(total: total_count, message: 'Apple Musicトラックを更新しています')

        tracks.eager_load(:album, :apple_music_album, :track).find_in_batches(batch_size: 50) do |apple_music_tracks|
          AppleMusicClient::Track.update_tracks(apple_music_tracks)
          count += apple_music_tracks.size
          Admin::ActionProgress.update(
            current: count,
            total: total_count,
            message: "Apple Musicトラックを更新しています: #{count}/#{total_count}"
          )
          sleep 0.5
        end

        succeed 'Done!'
      end
    end

    class UpdateLineMusicAlbum < BaseAction
      extend OverwritesExistingData

      self.action_name = 'LINE MUSIC アルバムを更新'

      def handle(_args)
        updated_count = 0
        error_count = 0
        total_count = LineMusicAlbum.count
        Admin::ActionProgress.start(total: total_count, message: 'LINE MUSICアルバムを更新しています')

        LineMusicAlbum.find_each do |line_music_album|
          Rails.logger.info "Fetching LINE MUSIC album: #{line_music_album.line_music_id}"
          lm_album = LineMusic::Album.find(line_music_album.line_music_id)

          if lm_album.present?
            line_music_album.update(
              name: lm_album.album_title,
              total_tracks: lm_album.track_total_count,
              payload: lm_album.as_json
            )
            updated_count += 1
          end
        rescue Faraday::ConnectionFailed => e
          Rails.logger.error "Connection failed for album #{line_music_album.line_music_id}: #{e.message}"
          error_count += 1
        rescue Faraday::TimeoutError => e
          Rails.logger.error "Timeout for album #{line_music_album.line_music_id}: #{e.message}"
          error_count += 1
        rescue StandardError => e
          Rails.logger.error "Error updating album #{line_music_album.line_music_id}: #{e.class} - #{e.message}"
          error_count += 1
        ensure
          Admin::ActionProgress.advance(message: "アルバムを処理しています: #{line_music_album.name}")
        end

        if error_count.positive?
          warn "更新完了: #{updated_count}件成功、#{error_count}件エラー"
        else
          succeed "更新完了: #{updated_count}件成功"
        end
      end
    end

    class UpdateLineMusicTrack < BaseAction
      extend OverwritesExistingData

      self.action_name = 'LINE MUSIC トラックを更新'

      def handle(_args)
        Rails.logger.info 'LINE MUSIC トラック更新処理を開始します'

        album_count = LineMusicAlbum.count
        Rails.logger.info "処理対象アルバム数: #{album_count}件"
        Admin::ActionProgress.start(total: album_count, message: 'LINE MUSICトラックを更新しています')

        processed_count = 0
        updated_count = 0

        LineMusicAlbum.eager_load(:line_music_tracks).find_each do |line_music_album|
          processed_count += 1
          Rails.logger.info "アルバム処理中 (#{processed_count}/#{album_count}): #{line_music_album.name}"

          begin
            with_retry(max_attempts: 3) do
              Rails.logger.info "LINE MUSIC トラック取得: アルバムID #{line_music_album.line_music_id}"
              lm_tracks = LineMusic::Album.tracks(line_music_album.line_music_id)
              Rails.logger.info "LINE MUSIC トラック取得成功: #{lm_tracks.size}件"

              track_count = line_music_album.line_music_tracks.size
              Rails.logger.info "更新対象トラック数: #{track_count}件"

              track_processed = 0
              line_music_album.line_music_tracks.each do |line_music_track|
                track_processed += 1
                Rails.logger.info "トラック処理中 (#{track_processed}/#{track_count}): #{line_music_track.name}"

                lm_track = lm_tracks.find { it.track_id == line_music_track.line_music_id }

                if lm_track.blank?
                  Rails.logger.warn "LINE MUSIC トラックが見つかりませんでした: #{line_music_track.line_music_id}"
                  next
                end

                Rails.logger.info "トラック情報更新: #{lm_track.track_title}"
                line_music_track.update(
                  name: lm_track.track_title,
                  disc_number: lm_track.disc_number,
                  track_number: lm_track.track_number,
                  payload: lm_track.as_json
                )
                updated_count += 1
                Rails.logger.info "トラック情報を更新しました: #{lm_track.track_title}"
              end
            end
          rescue StandardError => e
            Rails.logger.error "アルバム処理中にエラーが発生しました: #{line_music_album.name} - #{e.message}"
          end

          Rails.logger.info "#{processed_count}件のアルバムを処理しました (更新済みトラック: #{updated_count}件)" if (processed_count % 10).zero?
          Admin::ActionProgress.update(
            current: processed_count,
            total: album_count,
            message: "アルバムを処理しています: #{processed_count}/#{album_count} #{line_music_album.name}"
          )
        end

        Rails.logger.info "LINE MUSIC トラック更新処理が完了しました: 合計 #{processed_count}件のアルバム、#{updated_count}件のトラックを処理しました"
        succeed "処理が完了しました！ #{processed_count}件のアルバム、#{updated_count}件のトラックを処理しました。"
      end

      private

      def with_retry(max_attempts: 3, retry_delay: 2)
        attempts = 0
        begin
          attempts += 1
          yield
        rescue Faraday::ConnectionFailed, Net::OpenTimeout => e
          if attempts < max_attempts
            Rails.logger.warn "接続エラーが発生しました。#{attempts}回目のリトライを実行します: #{e.message}"
            sleep retry_delay * attempts
            retry
          end

          Rails.logger.error "最大リトライ回数(#{max_attempts}回)に達しました: #{e.message}"
          raise
        end
      end
    end

    class UpdateSpotifyAlbum < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Spotify アルバムを更新'

      def handle(_args)
        count = 0
        max_count = SpotifyAlbum.active.count
        SpotifyAlbum.active.eager_load(:album).find_in_batches(batch_size: 20) do |spotify_albums|
          SpotifyRetry.with_retry(source: 'Admin::Actions::UpdateSpotifyAlbum') do |attempt, exception|
            warn "try #{attempt} failed with exception: #{exception}" if attempt.positive?

            SpotifyClient::Album.update_albums(spotify_albums)
          end
          count += spotify_albums.size
          inform "Spotify アルバム: #{count}/#{max_count} Progress: #{progress_percent(count, max_count)}%"
          sleep 0.5
        end

        succeed 'Done!'
      end
    end

    class UpdateSpotifyTrack < BaseAction
      extend OverwritesExistingData

      self.action_name = 'Spotify トラックを更新'

      def handle(_args)
        count = 0
        tracks = StreamingService.find!(:spotify).current_tracks
        max_count = tracks.count
        tracks.eager_load(:album, :spotify_album, :track).find_in_batches(batch_size: 50) do |spotify_tracks|
          SpotifyRetry.with_retry(source: 'Admin::Actions::UpdateSpotifyTrack') do |attempt, exception|
            warn "try #{attempt} failed with exception: #{exception}" if attempt.positive?

            SpotifyClient::Track.update_tracks(spotify_tracks)
          end
          count += spotify_tracks.size
          inform "Spotify 楽曲: #{count}/#{max_count} Progress: #{progress_percent(count, max_count)}%"
          sleep 0.5
        end

        succeed 'Done!'
      end
    end

    class UpdateYtmusicAlbumPayload < BaseAction
      self.action_name = 'YouTube Music アルバムのペイロードを更新'

      def handle(**args)
        ytmusic_album = args[:models]&.first || ytmusic_album_from_fields(args)
        return error("レコードが見つかりませんでした。args: #{args.keys}") if ytmusic_album.nil?

        begin
          Rails.logger.info "YouTube Music アルバムのペイロードを更新: #{ytmusic_album.browse_id}"

          album = YtMusic::Album.find(ytmusic_album.browse_id)

          if album.nil?
            error('YouTube Musicからアルバム情報を取得できませんでした')
            return
          end

          url = "https://music.youtube.com/browse/#{ytmusic_album.browse_id}"
          unless ytmusic_album.update_album(album, url)
            error("アルバム「#{album.title}」: 縮退レスポンスのためスキップしました")
            return
          end

          Rails.logger.info "ペイロード更新成功: #{album.title}"
          succeed "アルバム「#{album.title}」のペイロードを更新しました"
        rescue StandardError => e
          Rails.logger.error "ペイロード更新エラー: #{e.class} - #{e.message}"
          error "更新中にエラーが発生しました: #{e.message}"
        end
      end
    end

    class FetchYtmusicAlbumDistributionDate < BaseAction
      self.action_name = 'YouTube Music配信日を取得（対象アルバムのみ）'

      def handle(**args)
        ytmusic_album = args[:models]&.first || ytmusic_album_from_fields(args)
        return error("レコードが見つかりませんでした。args: #{args.keys}") if ytmusic_album.nil?

        outcome = DistributionDate::YtmusicCollector.new(apply: true, only_missing: true, out: StringIO.new).collect_album(ytmusic_album.id)
        ytmusic_album.reload

        case outcome.status
        when :updated
          succeed "アルバム「#{ytmusic_album.name}」の配信日を #{ytmusic_album.distributed_on}" \
                  "（#{ytmusic_album.distribution_source}）として算出しました（取得動画数: #{outcome.fetched_count}件）"
        when :failed
          warn "アルバム「#{ytmusic_album.name}」は配信日を算出できませんでした（distribution_source: #{ytmusic_album.distribution_source}）"
        when :degraded
          warn "アルバム「#{ytmusic_album.name}」は一部の動画取得が縮退したままのため、再実行が必要です（取得動画数: #{outcome.fetched_count}件）"
        when :not_found
          error 'YouTube Musicアルバムが見つかりませんでした'
        else
          error 'YouTube Music配信日の取得中にエラーが発生しました'
        end
      end
    end

    class UpdateYtmusicAlbumTrack < BaseAction
      extend OverwritesExistingData

      self.action_name = 'YouTube Music アルバム・トラックを更新'

      def handle(_args)
        total_count = YtmusicAlbum.selected.count
        Admin::ActionProgress.start(total: total_count, message: 'YouTube Musicアルバム・トラックを更新しています')
        skipped = []

        YtmusicAlbum.selected.find_each do |ytmusic_album|
          album = YtMusic::Album.find(ytmusic_album.browse_id)
          url = "https://music.youtube.com/browse/#{ytmusic_album.browse_id}"
          unless album && ytmusic_album.update_album(album, url)
            Admin::ActionProgress.advance(message: "更新を見送りました: #{ytmusic_album.name}")
            skipped << ytmusic_album.browse_id
            next
          end

          YtmusicTrack.process_album(ytmusic_album.album)
          Admin::ActionProgress.advance(message: "アルバムを処理しています: #{ytmusic_album.name}")
        end

        return warn "アルバムと楽曲の更新を見送りました: #{skipped.join(', ')}" if skipped.any?

        succeed 'Done!'
      end
    end
  end
end
