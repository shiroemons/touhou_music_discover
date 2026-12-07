# frozen_string_literal: true

module Admin
  module Resources
    module FilterHelper
      include FilterComboboxHelper

      def admin_filter_field(filter, value)
        case filter[:control]
        when :combobox then admin_filter_combobox(filter, value)
        when :reference then admin_filter_reference(filter, value)
        else admin_filter_select(filter, value)
        end
      end

      private

      # 選んでいないときは絞り込みの名前を、選んだら選んだ値をそのまま見せる。札を別に並べなくても条件が読める。
      def admin_filter_select(filter, value)
        options = filter[:options].map { |option_value, label| [label, option_value] }
        options.unshift([filter[:label], '']) if filter[:include_blank]

        select_tag "filters[#{filter[:attribute]}]",
                   options_for_select(options, value),
                   id: "filters_#{filter[:attribute]}",
                   class: 'adm-filter-select',
                   aria: { label: filter[:label] },
                   data: { active: value.present? && value != filter[:default] },
                   onchange: 'this.form.requestSubmit()'
      end

      def admin_filter_reference(filter, value)
        return if value.blank?

        name = filter.fetch(:describe).call(value) || value
        remaining_filters = request.query_parameters.fetch(:filters, {}).except(filter[:attribute])
        remove_url = admin_current_path(filters: remaining_filters.presence, page: nil)

        tag.span(class: 'adm-chip') do
          safe_join(
            [
              hidden_field_tag("filters[#{filter[:attribute]}]", value, id: nil),
              tag.span("#{filter[:label]}: #{name}"),
              link_to('×', remove_url, aria: { label: t('admin.filters.remove_selected', label: filter[:label]) })
            ]
          )
        end
      end
    end
  end
end
