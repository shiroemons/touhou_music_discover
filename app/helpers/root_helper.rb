# frozen_string_literal: true

module RootHelper
  # 完了したときは該当の行に時刻を出すだけなので、:completed のパネルはない。
  ROOT_STATUS_CLASSES = {
    running: 'adm-alert--info', partial: 'adm-alert--warn', interrupted: 'adm-alert--warn', failed: 'adm-alert--crit'
  }.freeze

  def pagy_nav(pagy)
    pagy.series_nav
  end

  # 一覧と進捗は flash を読まないので、更新中に押したときの案内が残る。終わった後に出すと嘘になるため除く。
  def root_flash
    flash.reject { |_type, message| message == t('spotify.playlists.alerts.update_in_progress') }
  end

  def root_status_class(update) = ROOT_STATUS_CLASSES[update&.state]

  def root_target_name(type) = t("spotify.playlists.update_types.#{type}")

  def root_account_name(user) = user&.nickname.presence || t('root.index.account_fallback')

  # 記録は去年のものかもしれないので、今年でなければ年も付ける。
  def root_time(time)
    l(time, format: time.year == Time.zone.today.year ? '%-m/%-d %H:%M' : '%Y/%-m/%-d %H:%M') if time
  end

  # 日時のない行を「一度も更新していない」と読まれないよう、日時を出すときは最後の 1 回だけだと添える。
  def root_targets_note(update)
    if update&.running? then t('root.index.targets.body_running')
    elsif update&.completed_at then t('root.index.targets.body_recorded')
    else t('root.index.targets.body')
    end
  end

  def root_record_text(update)
    t("root.index.record.#{update.state}", time: root_time(update.completed_at), number: update.failed_count)
  end

  # どこまで進んだか。トップは自動で更新しないので、更新中の数にはいつの値かを添える。
  def root_progress_text(update)
    parts = []
    if update.total.positive?
      parts << t('root.index.progress', total: update.total, current: update.current)
    elsif update.running?
      parts << t('root.index.running.preparing')
    end
    parts << t('root.index.running.as_of', time: l(Time.current, format: '%H:%M')) if update.running?
    parts << t('root.index.started', time: root_time(update.started_at)) if update.started_at
    parts.join(' · ')
  end

  # 確認で黄色く伝えること。記録は 1 件しか残らないので、始めると前回の失敗の一覧や停止の目印も消える。
  def root_confirm_warnings(overview)
    last_update = overview.last_update
    warnings = [t('root.index.confirm.manual_tracks'), t('root.index.confirm.no_stop')]
    warnings << t('root.index.confirm.replaces_record', target: root_target_name(last_update.type)) if root_status_class(last_update)
    warnings << t('root.index.confirm.rate_limited') if overview.rate_limit
    warnings
  end
end
