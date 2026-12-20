# frozen_string_literal: true

module AffectsAlbumTitle
  extend ActiveSupport::Concern

  # 関連を別インスタンスで更新しても一覧の一括解決を再利用できるよう、読み取り時のDB照会を避ける。
  class Revisions < ActiveSupport::CurrentAttributes
    attribute :versions, default: -> { {} }

    def version(key)
      versions[key] ||= Object.new
    end
  end

  included do
    after_save :invalidate_album_title
    after_destroy :invalidate_album_title
    after_rollback :invalidate_album_title
  end

  private

  def invalidate_album_title
    key = is_a?(Track) ? :jan_code : :album_id
    [self[key], *saved_change_to_attribute(key)].compact.each { |id| Revisions.versions.delete(id) }
  end
end
