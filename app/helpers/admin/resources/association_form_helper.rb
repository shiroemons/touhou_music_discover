# frozen_string_literal: true

module Admin
  module Resources
    module AssociationFormHelper
      def admin_association_select(form, resource_config, association, field:)
        value = field.fetch(:value)
        field_id = field.fetch(:id)
        input_options = field.fetch(:options, {})
        selected_option = admin_association_selected_option(association, value)
        placeholder = selected_option.present? ? t('admin.form.association_change_placeholder') : t('admin.form.association_search_placeholder')

        tag.div(
          class: 'admin-association-combobox',
          data: {
            controller: 'admin-association-select',
            admin_association_select_url_value: admin_resource_association_options_path(resource_config.key, association.foreign_key),
            admin_association_select_error_text_value: t('admin.form.association_load_error'),
            admin_association_select_retry_text_value: t('admin.form.association_retry'),
            admin_association_select_empty_text_value: t('admin.form.association_empty')
          }
        ) do
          safe_join(
            [
              form.hidden_field(association.foreign_key, value:, id: "#{field_id}_value", data: { admin_association_select_target: 'hidden' }),
              admin_association_combobox_frame(field_id, placeholder, selected_option, input_options)
            ]
          )
        end
      end

      private

      def admin_association_combobox_frame(field_id, placeholder, selected_option, input_options)
        tag.div(class: 'admin-association-combobox-frame') do
          safe_join(
            [
              admin_icon(:search),
              admin_association_search_input(field_id, placeholder, selected_option, input_options),
              tag.div(
                nil,
                id: "#{field_id}_listbox",
                class: 'admin-association-listbox',
                role: 'listbox',
                aria: { live: 'polite' },
                hidden: true,
                data: { admin_association_select_target: 'listbox' }
              )
            ]
          )
        end
      end

      def admin_association_search_input(field_id, placeholder, selected_option, input_options)
        tag.input(
          type: 'search',
          id: field_id,
          class: 'adm-input admin-association-combobox-input',
          placeholder:,
          value: selected_option&.first,
          autocomplete: 'off',
          role: 'combobox',
          aria: {
            autocomplete: 'list',
            expanded: false,
            controls: "#{field_id}_listbox",
            **input_options.fetch(:aria, {})
          },
          data: {
            admin_association_select_target: 'input',
            action: [
              'focus->admin-association-select#focus',
              'input->admin-association-select#filter',
              'keydown->admin-association-select#keydown',
              'blur->admin-association-select#blur'
            ].join(' ')
          }
        )
      end

      def admin_association_selected_option(association, value)
        return if value.blank?

        record = association.klass.find_by(association.association_primary_key => value)
        return if record.blank?

        [Admin::AssociationOption.label(record), record.public_send(association.association_primary_key)]
      end
    end
  end
end
