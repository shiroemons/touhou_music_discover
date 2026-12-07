# frozen_string_literal: true

module Admin
  module Resources
    module FormErrorHelper
      def admin_error_messages(resource_config, errors)
        errors.map do |error|
          next error.message if error.attribute == :base

          field = admin_error_field(resource_config, error)
          t('errors.format', attribute: resource_config.attribute_label(field), message: admin_error_reason(error, field))
        end.uniq
      end

      def admin_form_error_messages(record, resource_config, attribute)
        admin_error_messages(resource_config, record.errors.select { admin_error_field(resource_config, it) == attribute.to_s })
      end

      def admin_field_input_options(field_errors, field_error_id)
        return {} if field_errors.empty?

        { aria: { invalid: true, describedby: field_error_id } }
      end

      def admin_field_errors(field_errors, field_error_id)
        return if field_errors.empty?

        tag.ul(id: field_error_id, class: 'adm-error admin-field-error-list') do
          safe_join(field_errors.map { |message| tag.li(message) })
        end
      end

      def admin_field_error_id(resource_config, attribute)
        "#{admin_field_id(resource_config, attribute)}_error"
      end

      private

      # 当てはまる相手がいないキーを入れたときも、Rails は「入力してください」と伝える。
      def admin_error_reason(error, field)
        unknown_key = error.type == :blank && field != error.attribute.to_s && error.base[field].present?
        unknown_key ? t('admin.form.association_not_found') : error.message
      end

      # 関連先がないエラーは関連の名前に付く。フォームにあるのは外部キーの欄なので、そこに結び付ける。
      def admin_error_field(resource_config, error)
        (resource_config.model_class.reflect_on_association(error.attribute)&.foreign_key || error.attribute).to_s
      end
    end
  end
end
