# frozen_string_literal: true

module Admin
  module HomeHelper
    STEP_MARKS = { 'done' => '✓', 'fail' => '!' }.freeze
    NAMED_WAVES_LIMIT = 2

    def home_date(date) = l(date.to_date, format: '%-m/%-d')

    def home_number(value) = number_with_delimiter(value)

    # 行き先の一覧の件数と必ず一致する数字。一致をテストで確かめられるように、数を属性にも持たせる。
    def home_count_link(list_count, text = nil, **, &)
      link_to(list_count.href, data: { home_count: list_count.count }, **) { text || capture(&) }
    end

    def home_step_marker(step, primary:)
      case step.state
      when :failed then 'fail'
      when :running then 'running'
      else
        return 'now' if step == primary

        step.needs_attention? || step.state == :idle ? 'later' : 'done'
      end
    end

    def home_step_mark(marker, number) = STEP_MARKS.fetch(marker, number)

    # 見出しの右に出す状態。丸の色と形だけに頼らず、文でも伝える。
    def home_step_status(step, overview:, export:)
      case step.state
      when :failed then t('admin.home.status.failed')
      when :running then home_run_status(step.run)
      when :todo then [t('admin.home.status.todo'), *home_step_counts(step)].join(' · ')
      else home_finished_status(step, overview:, export:)
      end
    end

    def home_count_text(step, list_count)
      t("admin.home.#{step.key}.counts.#{list_count.key}", number: home_number(list_count.count))
    end

    def home_run_status(run)
      progress = t('admin.actions.progress.count', current: run['current'], total: run['total']) if run['total'].to_i.positive?
      [t("admin.active_runs.states.#{run['job_state']}"), progress].compact.join(' · ')
    end

    def home_forecast_timing(forecast)
      today = Time.zone.today
      t("admin.home.forecast.timing.#{forecast.phase(today)}", number: home_number(forecast.days_left(today)))
    end

    # 見込みの根拠と幅。日付だけでは、決まった予定のように読めるため。
    def home_forecast_reason(forecast)
      t('admin.home.forecast.reason', count: forecast.intervals_count, date: home_date(forecast.expected_on),
                                      from: home_date(forecast.earliest_on), to: home_date(forecast.latest_on))
    end

    def home_unfinished_waves(waves)
      named = waves.first(NAMED_WAVES_LIMIT).map do |wave|
        t('admin.home.waves.wave', date: home_date(wave.starts_on), number: home_number(wave.missing_albums_count))
      end
      rest = waves.drop(NAMED_WAVES_LIMIT).sum(&:missing_albums_count)
      named << t('admin.home.waves.others', number: home_number(rest)) if rest.positive?
      named.join('、')
    end

    # 壁に並ぶ順の、一覧へのリンクと文。
    def home_remaining_counts(workflow, overview)
      originals = workflow.steps.find { |step| step.key == :originals }.counts[:albums]
      missing = overview.gaps.missing

      [
        ([originals, t('admin.home.remaining.originals', number: home_number(originals.count))] if originals),
        *workflow.checks.map { |list_count| [list_count, t("admin.home.checks.#{list_count.key}", number: home_number(list_count.count))] },
        ([missing, t('admin.home.delivery.missing', number: home_number(missing.count))] if missing.any?)
      ].compact
    end

    # 差し替え候補を取り合うアルバムは、名前もサークルも同じで見分けられない。
    def home_remaining_sub(item)
      item.key == :line_music_replacements ? item.jan_code : item.circle_name
    end

    def home_remaining_note(item)
      return t('admin.home.originals.missing_tracks', number: home_number(item.missing_tracks_count)) if item.key == :originals

      t("admin.home.remaining.notes.#{item.key}", services: item.absent_services.map(&:label).join('・'))
    end

    private

    def home_step_counts(step)
      return step.counts.values.map { |list_count| home_count_text(step, list_count) } unless step.key == :originals

      [t('admin.home.originals.remaining', tracks: home_number(step.counts[:tracks].count), albums: home_number(step.counts[:albums].count))]
    end

    def home_finished_status(step, overview:, export:)
      case [step.key, step.state]
      in [:take_in, :done] then home_import_status(overview)
      in [:take_in, _] then t('admin.home.take_in.none')
      in [:complete, _] then home_complete_status(step)
      in [:originals, :idle] then t('admin.home.originals.after_import', number: home_number(step.counts[:albums].count))
      in [:publish, :done] then t('admin.home.publish.recorded', date: home_date(export.recorded_at.in_time_zone))
      in [:publish, _] then t('admin.home.publish.none')
      else t('admin.home.status.done')
      end
    end

    def home_import_status(overview)
      imported_on = overview.latest_wave.ends_at.in_time_zone.to_date
      forecast = overview.release_forecast
      parts = [t('admin.home.take_in.last_import', date: home_date(imported_on), ago: t('admin.home.days_ago', count: (Time.zone.today - imported_on).to_i))]
      parts << t("admin.home.take_in.next_release.#{forecast.phase(Time.zone.today)}", date: home_date(forecast.expected_on)) if forecast
      safe_join(parts.map { tag.span(it) }, ' · ')
    end

    def home_complete_status(step)
      return t('admin.home.status.done') if step.waiting.empty?

      services = step.waiting.map do |waiting|
        t('admin.home.complete.waiting_service', service: waiting.service.label, number: home_number(waiting.missing.count))
      end
      [t('admin.home.status.done'), t('admin.home.complete.waiting', services: services.join('・'))].join(' · ')
    end
  end
end
