# frozen_string_literal: true

module Spotify
  module PlaylistUpdatesHelper
    # 完了したときは該当の行に時刻を出すだけなので、:completed のパネルはない。
    STATUS_CLASSES = {
      running: 'adm-alert--info', partial: 'adm-alert--warn', interrupted: 'adm-alert--warn', failed: 'adm-alert--crit'
    }.freeze

    # 一覧と進捗は flash を読まないので、更新中に押したときの案内が残る。終わった後に出すと嘘になるため除く。
    def playlist_update_flash
      flash.reject { |_type, message| message == t('spotify.playlists.alerts.update_in_progress') }
    end

    def playlist_update_status_class(update) = STATUS_CLASSES[update&.state]

    def playlist_update_target_name(type) = t("spotify.playlists.update_types.#{type}")

    def playlist_update_account_name(user) = user&.nickname.presence || t('spotify.playlist_updates.index.account_fallback')

    # 記録は去年のものかもしれないので、今年でなければ年も付ける。
    def playlist_update_time(time)
      l(time, format: time.year == Time.zone.today.year ? '%-m/%-d %H:%M' : '%Y/%-m/%-d %H:%M') if time
    end

    # 日時のない行を「一度も更新していない」と読まれないよう、日時を出すときは最後の 1 回だけだと添える。
    def playlist_update_targets_note(update)
      if update&.running? then t('spotify.playlist_updates.index.targets.body_running')
      elsif update&.completed_at then t('spotify.playlist_updates.index.targets.body_recorded')
      else t('spotify.playlist_updates.index.targets.body')
      end
    end

    def playlist_update_record_text(update)
      t("spotify.playlist_updates.index.record.#{update.state}", time: playlist_update_time(update.completed_at), number: update.failed_count)
    end

    # どこまで進んだか。この画面は自動で更新しないので、更新中の数にはいつの値かを添える。
    def playlist_update_progress_text(update)
      parts = []
      if update.total.positive?
        parts << t('spotify.playlist_updates.index.progress', total: update.total, current: update.current)
      elsif update.running?
        parts << t('spotify.playlist_updates.index.running.preparing')
      end
      parts << t('spotify.playlist_updates.index.running.as_of', time: l(Time.current, format: '%H:%M')) if update.running?
      parts << t('spotify.playlist_updates.index.started', time: playlist_update_time(update.started_at)) if update.started_at
      parts.join(' · ')
    end

    # 確認で黄色く伝えること。記録は 1 件しか残らないので、始めると前回の失敗の一覧や停止の目印も消える。
    def playlist_update_confirm_warnings(overview)
      last_update = overview.last_update
      warnings = [t('spotify.playlist_updates.index.confirm.manual_tracks'), t('spotify.playlist_updates.index.confirm.no_stop')]
      warnings << t('spotify.playlist_updates.index.confirm.replaces_record', target: playlist_update_target_name(last_update.type)) if playlist_update_status_class(last_update)
      warnings << t('spotify.playlist_updates.index.confirm.rate_limited') if overview.rate_limit
      warnings
    end
  end
end
