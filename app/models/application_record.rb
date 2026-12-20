# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  # ロールバックされた行や既存行の更新は取り込みの追加件数に含めない。
  after_create_commit { Admin::BulkRetrievalTracker.current&.created(self.class.table_name) }
end
