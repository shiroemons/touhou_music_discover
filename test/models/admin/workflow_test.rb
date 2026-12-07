# frozen_string_literal: true

require 'test_helper'

module Admin
  class WorkflowTest < ActiveSupport::TestCase
    include AdminHomeScenarios

    test 'starts from taking in albums while the catalog is empty' do
      workflow = build_workflow

      assert_equal({ take_in: :idle, complete: :done, originals: :done, publish: :idle }, states(workflow))
      assert_primary workflow, :take_in, :take_in
    end

    test 'completes the latest wave before assigning original songs' do
      register_album('9798000000010', circle: nil, dated: false)

      workflow = build_workflow
      step = workflow.primary

      assert_equal({ take_in: :done, complete: :todo, originals: :todo, publish: :idle }, states(workflow))
      assert_primary workflow, :complete, :choose_circles
      assert_equal({ missing_circles: 1, undated_albums: 1 }, step.counts.transform_values(&:count))
      assert_equal %i[choose_circles fetch_distribution_dates], step.actions.map(&:key)
    end

    test 'asks for circles only on Touhou albums of the latest wave' do
      register_finished_album('9798000000010', circle: nil, registered_at: 40.days.ago, assigned_at: 35.days.ago)
      register_finished_album('9798000000020', circle: nil, title: 'オリジナル').update!(is_touhou: false)

      workflow = build_workflow

      assert_equal :done, states(workflow).fetch(:complete)
      assert_equal [:missing_circles], workflow.checks.map(&:key)
      assert_equal [1], workflow.checks.map(&:count)
    end

    test 'does not repeat the circles of the latest wave in the checks' do
      register_album('9798000000010', circle: nil)

      assert_empty build_workflow.checks
    end

    test 'lets albums that a service does not have wait without stopping the next step' do
      register_album('9798000000010', services: %i[spotify apple_music ytmusic])

      workflow = build_workflow
      step = workflow.steps.second
      waiting = step.waiting.sole

      assert_equal :done, step.state
      assert_equal [:line_music, 1, :search], [waiting.service.key, waiting.missing.count, waiting.action.key]
      assert_primary workflow, :originals, :assign
    end

    test 'does not offer an action that is already running' do
      register_finished_album('9798000000010', dated: false, services: %i[spotify apple_music ytmusic])
      dates_run = start_action_run('ytmusic_albums', 'fetch_ytmusic_distribution_dates')
      search_run = start_action_run('line_music_albums', 'fetch_line_music_album')

      while_running(dates_run, search_run) do
        step = build_workflow.steps.second

        assert_equal :running, step.state
        assert_equal [:show_progress], step.actions.map(&:key)
        assert_equal :show_progress, step.waiting.sole.action.key
      end
    end

    test 'moves on to albums registered before the running import' do
      enqueued_at = 1.hour.ago
      register_album('9798000000010', registered_at: enqueued_at - 1.day)
      register_album('9798000000020', registered_at: enqueued_at + 10.minutes, circle: nil, dated: false)
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at:)

      while_running(run) do
        workflow = build_workflow

        assert_equal({ take_in: :running, complete: :running, originals: :todo, publish: :idle }, states(workflow))
        assert_primary workflow, :originals, :assign
        assert_includes workflow.primary.actions.first.href, 'album=9798000000010'
        assert_equal %w[9798000000010], workflow.next_albums.map(&:jan_code)
      end
    end

    test 'shows the progress while the running import is the only source of work' do
      run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)
      register_album('9798000000010', registered_at: 10.minutes.ago)

      while_running(run) do
        workflow = build_workflow

        assert_equal :idle, states(workflow).fetch(:originals)
        assert_primary workflow, :take_in, :show_progress
        assert_includes workflow.primary.actions.first.href, run
      end
    end

    test 'puts a failed import first until it succeeds' do
      register_album('9798000000010')
      failed_run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 2.hours.ago)
      ActionRun.fail!(failed_run, StandardError.new('connection lost'))

      assert_primary build_workflow, :take_in, :resume
      assert_equal 'connection lost', build_workflow.primary.run['result_message']

      succeeded_run = start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)
      ActionRun.update!(succeeded_run, status: 'completed')

      assert_primary build_workflow, :originals, :assign
    end

    test 'treats an import whose job disappeared as failed' do
      start_action_run('albums', 'bulk_retrieval', enqueued_at: 1.hour.ago)

      while_running { assert_primary build_workflow, :take_in, :resume }
    end

    test 'suggests automatic matches first and keeps the way to assign one by one' do
      register_auto_assignable_albums

      workflow = build_workflow
      step = workflow.primary

      assert_primary workflow, :originals, :auto_assign
      assert_equal 1, step.counts.fetch(:auto_assignable).count
      assert_equal %i[auto_assign assign_one_by_one], step.actions.map(&:key)
      assert_includes step.actions.last.href, 'album=9794000000020'
    end

    test 'waits for the automatic assignment to finish' do
      register_auto_assignable_albums
      run = start_action_run('tracks', 'auto_assign_original_songs')

      while_running(run) { assert_primary build_workflow, :originals, :show_progress }
    end

    test 'keeps the export available while original songs remain' do
      register_album('9798000000010')
      register_finished_album('9798000000020')

      workflow = build_workflow
      step = workflow.steps.last

      assert_primary workflow, :originals, :assign
      assert_equal :todo, step.state
      assert_equal [:export], step.actions.map(&:key)
    end

    test 'fixes the Touhou flags before the export' do
      register_finished_album('9798000000010')
      register_finished_album('9798000000020').update!(is_touhou: false)

      workflow = build_workflow

      assert_primary workflow, :publish, :fix_touhou_flags
      assert_equal({ touhou_flags: 1, export: 1 }, workflow.primary.counts.transform_values(&:count))
      assert_equal [:fix_touhou_flags], workflow.primary.actions.map(&:key)

      while_running(start_action_run('tracks', 'change_touhou_flag')) do
        assert_primary build_workflow, :publish, :show_progress
      end
    end

    test 'returns to taking in albums after everything is exported' do
      register_finished_album('9798000000010')

      assert_primary build_workflow, :publish, :export

      AlgoliaExport.new.record!(at: Time.current)
      workflow = build_workflow

      assert_equal [:done], states(workflow).values.uniq
      assert_primary workflow, :take_in, :take_in
      assert_empty workflow.checks
    end

    test 'skips the costly candidate search when every track has original songs' do
      register_finished_album('9798000000010')
      transfer = OriginalSongAssignments::Transfer
      transfer.define_singleton_method(:new) { raise 'must not be called' }

      assert_equal :done, states(build_workflow).fetch(:originals)
    ensure
      transfer.singleton_class.remove_method(:new)
    end

    private

    def build_workflow
      Workflow.new(overview: CatalogOverview.new, queue: OriginalSongQueue.new, export: AlgoliaExport.new, monitor: ActionRunMonitor.new)
    end

    def states(workflow) = workflow.steps.to_h { |step| [step.key, step.state] }

    def assert_primary(workflow, step_key, action_key)
      assert_equal [step_key, action_key], [workflow.primary.key, workflow.primary.actions.first.key]
    end
  end
end
