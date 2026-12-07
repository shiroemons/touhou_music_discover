# frozen_string_literal: true

module Admin
  module Resources
    module PaginationHelper
      def admin_records_summary(pagy)
        total_count = pagy.count.to_i
        return t('admin.pagination.empty_summary') unless total_count.positive?

        t('admin.pagination.summary', from: pagy.from, to: pagy.to, count: total_count)
      end

      def admin_pagination(pagy)
        return if pagy.pages <= 1

        tag.nav(class: 'adm-pagination', aria: { label: t('admin.pagination.aria_label') }) do
          safe_join(
            [
              tag.span(t('admin.pagination.summary', from: pagy.from, to: pagy.to, count: pagy.count), class: 'adm-pagination-summary'),
              admin_pagination_step(pagy.previous, t('admin.pagination.prev'), :chevron_left),
              *admin_pagination_series(pagy).map { |item| admin_pagination_item(item, pagy.page) },
              admin_pagination_step(pagy.next, t('admin.pagination.next'), :chevron_right)
            ]
          )
        end
      end

      private

      def admin_pagination_series(pagy)
        pages = ([1, pagy.pages] + ((pagy.page - 2)..(pagy.page + 2)).to_a)
                .grep(1..pagy.pages)
                .uniq
                .sort

        pages.each_cons(2).with_object([pages.first]) do |(previous_page, next_page), series|
          series << :gap if next_page - previous_page > 1
          series << next_page
        end
      end

      def admin_pagination_item(item, current_page)
        return tag.span('…', class: 'gap', aria: { hidden: true }) if item == :gap
        return tag.span(item, aria: { current: 'page' }) if item == current_page

        link_to item, admin_pagination_url(item), aria: { label: t('admin.pagination.go_to', page: item) }
      end

      def admin_pagination_step(page, label, icon)
        return if page.blank?

        link_to admin_icon(icon), admin_pagination_url(page), aria: { label: }
      end

      def admin_pagination_url(page)
        url_for(request.query_parameters.merge(page:))
      end
    end
  end
end
