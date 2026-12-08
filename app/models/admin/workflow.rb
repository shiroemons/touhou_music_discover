# frozen_string_literal: true

module Admin
  # 取り込みから公開までの4段の状態と、次に押すボタンを決める。
  class Workflow
    # state は :failed / :todo / :running / :done / :idle（まだ対象がない）。
    # counts は手を動かすと減る件数だけを持ち、0件は含めない。一覧に絞り込みがないものは href を持たない。
    # waiting は、サービス側に出るまで待つしかないもの。state には影響させない。
    Step = Data.define(:key, :state, :counts, :waiting, :actions, :run) do
      def initialize(counts: {}, waiting: [], actions: [], run: nil, **) = super

      def needs_attention? = state.in?(%i[failed todo])

      def running? = state == :running
    end
    Action = Data.define(:key, :href)
    Waiting = Data.define(:service, :missing, :action)

    NEXT_ALBUMS_LIMIT = 6
    # 押した後に実行中になるアクション。二重に実行させないため、実行中は対応するボタンを出さない。
    RUN_ACTION_KEYS = {
      choose_circles: 'set_circles',
      fetch_distribution_dates: 'fetch_ytmusic_distribution_dates',
      fix_touhou_flags: 'change_touhou_flag'
    }.freeze
    # そのサービスにないアルバムだけを探すアクション
    SEARCH_ACTIONS = {
      spotify: %w[spotify_albums fetch_missing_spotify_album_by_apple_music_jan],
      apple_music: %w[apple_music_albums fetch_missing_apple_music_albums_by_isrc],
      ytmusic: %w[ytmusic_albums fetch_ytmusic_album],
      line_music: %w[line_music_albums fetch_line_music_album]
    }.freeze

    def initialize(overview:, queue:, export:, monitor:)
      @overview = overview
      @queue = queue
      @export = export
      @monitor = monitor
    end

    def steps
      @steps ||= [take_in_step, complete_step, originals_step, publish_step]
    end

    def primary
      steps.find(&:needs_attention?) || steps.find(&:running?) || steps.first
    end

    # 急がない確認。0件は含めない。
    def checks
      @checks ||= [
        older_missing_circles,
        RemainingAlbums::SOURCES.fetch(:ytmusic_tracks).count,
        RemainingAlbums::SOURCES.fetch(:line_music_replacements).count
      ].compact.select(&:any?)
    end

    def remaining_albums
      @remaining_albums ||= RemainingAlbums.new(queue: next_queue).items
    end

    def next_queue = @next_queue ||= OriginalSongQueue.ready(active_runs:)

    def next_albums
      @next_albums ||= NextAlbum.for(next_queue.first(NEXT_ALBUMS_LIMIT))
    end

    private

    def take_in_step
      return running_step(:take_in, bulk_run) if bulk_run

      latest_run = @monitor.latest(resource_key: 'albums', action_key: 'bulk_retrieval')
      if latest_run && latest_run['status'] == 'error'
        Step.new(key: :take_in, state: :failed, actions: [action(:resume, 'albums', 'bulk_retrieval')], run: latest_run)
      else
        Step.new(key: :take_in, state: @overview.latest_wave ? :done : :idle, actions: [action(:take_in, 'albums', 'bulk_retrieval')])
      end
    end

    # サークルは一括取得の最後に自動で付き、配信もその途中で揃うため、実行中は手を出させない。
    def complete_step
      return running_step(:complete, bulk_run) if bulk_run

      counts = positive_counts(missing_circles, undated_albums)
      build_step(:complete, counts, [
                   (Action.new(key: :choose_circles, href: missing_circles.href) if counts.key?(:missing_circles)),
                   (action(:fetch_distribution_dates, 'ytmusic_albums', 'fetch_ytmusic_distribution_dates') if counts.key?(:undated_albums))
                 ], waiting:)
    end

    def originals_step
      return Step.new(key: :originals, state: :done) if @queue.tracks_count.zero?

      counts = {
        tracks: ListCount.new(key: :tracks, count: @queue.tracks_count, href: ListCount.path('tracks', { original_songs_count: 'none' })),
        albums: ListCount.new(key: :albums, count: @queue.albums_count, href: ListCount.path('albums', { tracks_original_songs: 'missing' }))
      }
      auto_assign_run = active_run('auto_assign_original_songs')
      return running_step(:originals, auto_assign_run, counts:) if auto_assign_run

      next_album = next_queue.first(1).first
      return Step.new(key: :originals, state: :idle, counts:) unless next_album

      href = routes.admin_track_original_song_assignments_path(album: next_album.jan_code)
      if auto_assignable_count.zero?
        Step.new(key: :originals, state: :todo, counts:, actions: [Action.new(key: :assign, href:)])
      else
        counts[:auto_assignable] = ListCount.new(key: :auto_assignable, count: auto_assignable_count, href: nil)
        auto_assign = action(:auto_assign, 'tracks', 'auto_assign_original_songs')
        Step.new(key: :originals, state: :todo, counts:, actions: [auto_assign, Action.new(key: :assign_one_by_one, href:)])
      end
    end

    # 東方フラグが違うままだと、公開すべきアルバムが出力待ちに入らないまま出力済みになる。直すまで出力は案内しない。
    def publish_step
      counts = positive_counts(
        ListCount.new(key: :touhou_flags, count: TouhouFlagAudit.new.count, href: nil),
        ListCount.new(key: :export, count: @export.pending_jans.size, href: nil)
      )
      actions = if counts.key?(:touhou_flags) then [action(:fix_touhou_flags, 'albums', 'change_touhou_flag')]
                elsif counts.key?(:export) then [Action.new(key: :export, href: nil)]
                else []
                end
      build_step(:publish, counts, actions, finished: @export.recorded_at ? :done : :idle)
    end

    def build_step(key, counts, actions, waiting: [], finished: :done)
      actions = actions.compact
      runs = actions.filter_map { |candidate| run_for(candidate) }
      remaining = actions.reject { |candidate| run_for(candidate) }
      return running_step(key, runs.first, counts:, waiting:) if runs.any? && remaining.empty?

      Step.new(key:, state: remaining.any? ? :todo : finished, counts:, waiting:, actions: remaining, run: runs.first)
    end

    def running_step(key, run, **)
      Step.new(key:, state: :running, actions: [progress_action(run)], run:, **)
    end

    # 東方以外のアルバムはサークルを付けずに残すことがあるため、東方だけを数える。
    def missing_circles
      @missing_circles ||= ListCount.for(
        'albums', { wave: @overview.latest_wave&.key, circle_status: 'missing', touhou: 'true' }, key: :missing_circles
      )
    end

    # 最新の回の分は2段目で出しているため、それより前の分が残っているときだけ出す。
    def older_missing_circles
      return if bulk_run

      all = RemainingAlbums::SOURCES.fetch(:missing_circles).count
      all if all.count > missing_circles.count
    end

    # 配信日を割り出せなかったアルバムは何度実行しても減らないため、まだ一度も試していないものだけを数える。
    def undated_albums
      @undated_albums ||= ListCount.new(
        key: :undated_albums, count: YtmusicAlbum.unscoped.where(distribution_fetched_at: nil).count, href: nil
      )
    end

    def waiting
      return [] unless @overview.latest_wave && @overview.latest_wave_missing.any?

      StreamingService.all.filter_map do |service|
        filters = { wave: @overview.latest_wave.key, not_delivered: service.key.to_s }
        missing = ListCount.for('albums', filters, key: service.key)
        next unless missing.any?

        resource_key, action_key = SEARCH_ACTIONS.fetch(service.key)
        run = active_run(action_key)
        Waiting.new(service:, missing:, action: run ? progress_action(run) : action(:search, resource_key, action_key))
      end
    end

    # 候補探しは全曲を読むため、未設定の曲があるときだけ呼ぶ。
    # 一括取得の実行中は、途中のアルバムが候補に混ざるので使わない。
    def auto_assignable_count
      @auto_assignable_count ||= bulk_run ? 0 : OriginalSongAssignments::Transfer.new.plan.assignments.size
    end

    def positive_counts(*counts) = counts.select(&:any?).index_by(&:key)

    def bulk_run = active_run('bulk_retrieval')

    def run_for(candidate) = active_run(RUN_ACTION_KEYS[candidate.key])

    def active_run(action_key) = active_runs.find { |run| run['action_key'] == action_key }

    def active_runs = @active_runs ||= @monitor.active

    def action(key, resource_key, action_key)
      Action.new(key:, href: routes.admin_resource_action_path(resource_key, action_key))
    end

    def progress_action(run) = Action.new(key: :show_progress, href: run['run_path'])

    def routes = Rails.application.routes.url_helpers
  end
end
