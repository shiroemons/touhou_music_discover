# frozen_string_literal: true

module Admin
  module CircleTotalsHelper
    def circle_totals_switch(selected)
      links = CircleTotalsController::ORDERS.map do |order|
        query = order == CircleTotalsController::ORDERS.first ? {} : { order: }
        link_to t("admin.circle_totals.order.#{order}"), admin_circle_totals_path(query), aria: { current: ('page' if selected == order) }
      end

      tag.nav(safe_join(links), class: 'adm-seg', aria: { label: t('admin.circle_totals.order.heading') })
    end

    def circle_totals_number(key, number) = t("admin.circle_totals.units.#{key}", number: number_with_delimiter(number))

    def circle_totals_heading(group, order)
      return t('admin.circle_totals.ranges.over', from: circle_totals_number(order, group.from)) if group.upto.nil?

      upto = circle_totals_number(order, group.upto)
      group.from == group.upto ? upto : t('admin.circle_totals.ranges.between', from: group.from, to: upto)
    end

    def circle_totals_name(circle) = circle.name.presence || t('admin.circle_totals.unnamed')
  end
end
