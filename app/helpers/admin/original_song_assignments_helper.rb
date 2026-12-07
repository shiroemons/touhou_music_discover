# frozen_string_literal: true

module Admin
  module OriginalSongAssignmentsHelper
    def admin_assignment_copy_button(value, label:, content: value, **options)
      copy_label = t('admin.original_song_assignments.copy_value', label:, value:)
      tag.button(
        content,
        type: 'button',
        title: copy_label,
        aria: { label: copy_label },
        **options,
        class: ['admin-copyable-value', options[:class]],
        data: {
          action: 'admin-clipboard#copy',
          admin_clipboard_text_value: value.to_s
        }
      )
    end

    # 自動で選んだ通常の表示名には付けない。手動の指定と代わりの名前だけ、元のサービスを知らせる。
    def admin_assignment_title_source_badge(album)
      resolution = album.display_title_resolution
      return unless resolution.override? || resolution.fallback?

      source = t("admin.values.album_title_source.#{resolution.source || 'unavailable'}")
      mode = t("admin.values.album_title_source_mode.#{resolution.override? ? 'override' : 'fallback'}")
      current, total = resolution.coverage

      tag.span("#{source}・#{mode}", class: 'adm-badge', title: t('admin.original_song_assignments.title_source_coverage', current:, total:))
    end

    def admin_assignment_form_data
      {
        controller: 'admin-clipboard admin-original-song-leave',
        admin_clipboard_success_message_value: t('admin.toast.copy_success'),
        admin_clipboard_failure_message_value: t('admin.toast.copy_failure'),
        admin_original_song_leave_leave_message_value: t('admin.original_song_assignments.leave_message'),
        admin_original_song_leave_pending_message_value: t('admin.original_song_assignments.pending_message'),
        admin_original_song_leave_unresolved_message_value: t('admin.original_song_assignments.unresolved_message')
      }
    end

    def admin_assignment_picker_data(options, autofocus:)
      {
        controller: 'admin-original-song-picker',
        admin_original_song_picker_url_value: admin_track_original_song_assignment_options_path,
        admin_original_song_picker_resolve_url_value: admin_resolve_track_original_song_assignments_path,
        admin_original_song_picker_error_text_value: t('admin.original_song_assignments.search_load_error'),
        admin_original_song_picker_retry_text_value: t('admin.original_song_assignments.search_retry'),
        admin_original_song_picker_overflow_text_value: t('admin.original_song_assignments.paste_overflow'),
        admin_original_song_picker_initial_options_value: options,
        admin_original_song_picker_autofocus_value: (true if autofocus)
      }
    end
  end
end
