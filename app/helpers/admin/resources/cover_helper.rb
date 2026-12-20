# frozen_string_literal: true

module Admin
  module Resources
    # ジャケットを並べる見せ方と、その切り替え。
    module CoverHelper
      VIEW_ICONS = { list: :list, covers: :grid, releases: :calendar }.freeze

      # 触れただけで先読みすると、その応答が押したときにも使われ、選んだ見せ方が保存されない。
      def admin_view_switch(list, current_view)
        return if list.views.one?

        links = list.views.map do |view|
          label = t("admin.lists.views.#{view}")
          changes = view == :releases ? { sort: nil, direction: nil } : { released_on: nil }
          link_to admin_current_path(view:, page: nil, **changes), title: label, aria: { current: ('page' if view == current_view) }, data: { turbo_prefetch: false } do
            safe_join([admin_icon(VIEW_ICONS.fetch(view)), tag.span(label)])
          end
        end

        tag.nav(safe_join(links), class: 'adm-seg adm-seg--view', aria: { label: t('admin.lists.views.heading') })
      end

      def admin_release_circle_links(album, filters)
        links = album.circles.map do |circle|
          path = admin_current_path(view: :releases, page: nil, filters: filters.merge('circle' => circle.id))
          link_to circle.name, path, title: t('admin.lists.releases.filter_circle', name: circle.name)
        end
        tag.small(safe_join(links, ' / '), class: 'adm-cover-circle') if links.any?
      end

      def admin_release_options(releases)
        options = releases.counts.map do |date, count|
          day = date&.iso8601 || t('admin.lists.releases.pending')
          ["#{day}（#{t('admin.home.albums', number: number_with_delimiter(count))}）", date&.iso8601 || 'pending']
        end
        if releases.selected && options.none? { |_, value| value == releases.selected }
          options.unshift([releases.selected == 'pending' ? t('admin.lists.releases.pending') : releases.selected, releases.selected])
        end
        options_for_select(options.unshift([t('admin.lists.releases.all'), '']), releases.selected)
      end

      # 並べ替えに使っている値。見えないと、なぜこの順番なのかがわからない。ほかの列の値は、いつもカードに出ている。
      def admin_cover_sorted_value(rows, record, list)
        column = list.column(params[:sort])
        return unless column&.sortable? && column.type.in?(%i[number date])

        value = rows.value(record, column.name)
        tag.small("#{admin_column_label(column)} #{column.type == :date ? value.iso8601 : number_with_delimiter(value)}", class: 'adm-num') if value
      end

      # 手を入れる必要があるアルバムだけに付ける。揃っている印まで並べると、足りないものが埋もれる。
      def admin_cover_marks(rows, record)
        states = rows.value(record, :delivery)
        gaps = %i[absent short].filter_map { |state| admin_cover_gap(states.select { |_key, value| value == state }.keys, state) }
        marks = [admin_missing_cell(record, rows.value(record, :missing_original_songs_count)), *gaps].compact

        tag.p(safe_join(marks), class: 'adm-cover-marks') if marks.any?
      end

      private

      # 揃っているサービスと並ばないため、頭文字だけでは配信中の印に見える。読み上げでは、頭文字の側に同じ言葉が入っている。
      def admin_cover_gap(service_keys, state)
        return if service_keys.empty?

        chips = service_keys.map { |key| admin_service_chip(Admin::StreamingService.find!(key), state) }
        tag.span(class: 'adm-svcs adm-svcs--plain') { safe_join([*chips, tag.small(t("admin.lists.gaps.#{state}"), aria: { hidden: true })]) }
      end
    end
  end
end
