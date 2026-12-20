# frozen_string_literal: true

module StreamingEdition
  extend ActiveSupport::Concern

  included do
    scope :selected, -> { where(selection_status: 'selected') }
    validates :selection_status, inclusion: { in: %w[selected candidate rejected] }
    before_create :select_first_edition
  end

  def selected?
    selection_status == 'selected'
  end

  def rejected?
    selection_status == 'rejected'
  end

  private

  def select_first_edition
    return if album_id.blank? || selection_reason.present? || rejected?

    # 検索ワーカーの同時登録や却下済み候補の再取得で採用版を変更しない。
    Album.unscoped.lock.find(album_id)
    self.selection_status = 'selected' unless self.class.unscoped.exists?(album_id:)
  end
end
