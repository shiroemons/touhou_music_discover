# frozen_string_literal: true

module Admin
  module ActionProgressHelper
    ProgressDisplay = Data.define(:step, :count, :percent)

    def admin_action_progress(run)
      step = admin_action_step(run)
      counts = step ? run.fetch('step_progress', {}) : run
      current = counts['current'].to_i
      total = counts['total'].to_i
      if total.positive?
        key = step && run['current'].to_i.zero? ? 'years' : 'count'
        count = t("admin.actions.progress.#{key}", current:, total:)
        percent = (current * 100.0 / total).round.clamp(0, current < total ? 99 : 100)
      elsif run['status'] == 'completed'
        percent = 100
      end
      ProgressDisplay.new(step:, count:, percent:)
    end

    private

    def admin_action_step(run)
      return unless run['action_key'] == 'bulk_retrieval' && run['status'] == 'processing'
      return unless run['current'].to_i < run['total'].to_i

      t('admin.actions.progress.step', current: run['current'].to_i + 1, total: run['total'])
    end
  end
end
