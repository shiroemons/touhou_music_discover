# frozen_string_literal: true

module Admin
  module Resources
    module FormInputHelper
      include AssociationFormHelper
      include TitleSourceFormHelper

      private

      def admin_input_for(form, resource_config, record, attribute, field_options: {})
        column = resource_config.column_for(attribute)
        value = record.public_send(attribute) if record.respond_to?(attribute)
        field_id = admin_field_id(resource_config, attribute)

        return admin_title_source_override_input(form, attribute, field_id, field_options) if record.is_a?(Album) && attribute.to_s == 'title_source_override'

        if record.persisted? && resource_config.readonly_attribute?(attribute)
          return admin_readonly_input(
            form,
            column,
            attribute,
            value,
            field: { id: field_id, options: field_options }
          )
        end

        association = resource_config.form_association_for(attribute)
        if association.present?
          return admin_association_select(
            form,
            resource_config,
            association,
            field: { id: field_id, options: field_options, value: }
          )
        end

        enum_options = resource_config.enum_options_for(attribute)
        # 値がないときは空欄から始め、先頭の値が選ばれたまま保存されないようにする。必須の欄に false を渡すと例外になる。
        return form.select(attribute, enum_options, { selected: value, include_blank: value.blank? || nil }, class: 'adm-select', id: field_id, **field_options) if enum_options

        return form.text_field(attribute, value:, class: 'adm-input', id: field_id, **field_options) if column.blank?

        case column.type
        when :boolean
          safe_join(
            [
              form.hidden_field(attribute, value: '0'),
              tag.div(class: 'adm-toggle') do
                form.check_box(
                  attribute,
                  { checked: ActiveModel::Type::Boolean.new.cast(value), class: 'adm-check', id: field_id }.merge(field_options),
                  '1',
                  '0'
                )
              end
            ]
          )
        when :text, :json, :jsonb
          text_value = value.is_a?(String) ? value : JSON.pretty_generate(value || {})
          form.text_area(
            attribute,
            value: text_value,
            rows: column.type.in?(%i[json jsonb]) ? 12 : 5,
            class: 'adm-textarea adm-mono',
            id: field_id,
            **field_options
          )
        when :integer, :float, :decimal
          form.number_field(
            attribute,
            value:,
            step: column.type == :integer ? 1 : 'any',
            class: 'adm-input',
            id: field_id,
            **field_options
          )
        when :date
          form.date_field(attribute, value:, class: 'adm-input', id: field_id, **field_options)
        when :datetime
          form.datetime_local_field(
            attribute,
            value: value&.strftime('%Y-%m-%dT%H:%M'),
            class: 'adm-input',
            id: field_id,
            **field_options
          )
        else
          form.text_field(attribute, value:, class: 'adm-input', id: field_id, **field_options)
        end
      end

      def admin_readonly_input(form, column, attribute, value, field:)
        field_id = field.fetch(:id)
        field_options = field.fetch(:options, {})
        classes = 'adm-input adm-readonly'

        if column&.type.in?(%i[text json jsonb])
          text_value = value.is_a?(String) ? value : JSON.pretty_generate(value || {})
          form.text_area(
            attribute,
            value: text_value,
            rows: column.type.in?(%i[json jsonb]) ? 12 : 5,
            class: "adm-textarea #{classes}",
            id: field_id,
            readonly: true,
            **field_options
          )
        else
          form.text_field(attribute, value:, class: classes, id: field_id, readonly: true, **field_options)
        end
      end
    end
  end
end
