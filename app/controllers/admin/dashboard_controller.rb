# frozen_string_literal: true

module Admin
  class DashboardController < BaseController
    before_action :authenticate_admin_if_configured

    def show
      @overview = CatalogOverview.new
      @export = AlgoliaExport.new
      @workflow = Workflow.new(overview: @overview, queue: OriginalSongQueue.new, export: @export, monitor: ActionRunMonitor.new)
    end

    def record_algolia_export
      AlgoliaExport.new.record!(at: Time.iso8601(params.expect(:checked_at)))

      redirect_to admin_root_path, notice: t('admin.home.publish.record_success')
    rescue ArgumentError
      redirect_to admin_root_path, alert: t('admin.home.publish.record_failure')
    rescue *ActionRunMonitor::REDIS_ERRORS => e
      Rails.logger.error("[Admin::DashboardController] Redis に出力の記録を保存できません: #{e.class} - #{e.message}")
      redirect_to admin_root_path, alert: t('admin.home.publish.record_unavailable')
    end
  end
end
