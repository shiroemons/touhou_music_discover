# frozen_string_literal: true

module Admin
  module Resources
    module ListHeadingHelper
      ARIA_SORTS = { 'asc' => 'ascending', 'desc' => 'descending' }.freeze

      def admin_column_label(column)
        t("admin.columns.#{column.name}")
      end

      def admin_column_heading(column)
        direction = admin_current_direction(column)

        tag.th(
          column.sortable? ? admin_sort_link(column, direction) : admin_column_label(column),
          scope: 'col',
          title: (t('admin.columns.delivery_title') if column.type == :delivery),
          aria: { sort: ARIA_SORTS[direction] },
          data: { type: column.type, hide: column.hide }
        )
      end

      # 表の見出しがない見せ方で、見出しの代わりに置く並べ替え。aria-sort は見出しにしか使えないため、向きは名前で伝える。
      def admin_sort_bar(list)
        links = list.columns.select(&:sortable?).map do |column|
          direction = admin_current_direction(column)
          label = t("admin.lists.sort.#{direction}", column: admin_column_label(column)) if direction
          admin_sort_link(column, direction, aria: { current: direction.present? || nil, label: }, data: { direction: })
        end

        tag.nav(class: 'adm-sortbar', aria: { label: t('admin.lists.sort.heading') }) do
          safe_join([tag.span(t('admin.lists.sort.heading'), aria: { hidden: true }), *links])
        end
      end

      private

      def admin_current_direction(column)
        return unless column.sortable? && params[:sort].to_s == column.name.to_s

        params[:direction].to_s == 'desc' ? 'desc' : 'asc'
      end

      # 数と日付は大きい・新しいものから見たいので、最初に押したときは降順にする。
      def admin_sort_link(column, current_direction, **)
        first_direction = column.type.in?(%i[number missing date]) ? 'desc' : 'asc'
        next_direction = { nil => first_direction, 'asc' => 'desc', 'desc' => 'asc' }.fetch(current_direction)

        link_to admin_column_label(column),
                admin_current_path(sort: column.name, direction: next_direction, page: nil),
                class: 'adm-sort', **
      end
    end
  end
end
