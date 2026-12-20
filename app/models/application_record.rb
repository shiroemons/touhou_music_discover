# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  # 参照先を一括移行しない通常更新では、参照に使うキーを変更させない。
  def self.immutable_reference(attribute)
    validate on: :update do
      errors.add(attribute, 'は変更できません') if will_save_change_to_attribute?(attribute)
    end
  end

  # ロールバックされた行や既存行の更新は取り込みの追加件数に含めない。
  after_create_commit { Admin::BulkRetrievalTracker.current&.created(self.class.table_name) }
end
