# frozen_string_literal: true

module StreamingTrackParent
  extend ActiveSupport::Concern

  class_methods do
    def check_parent(association)
      validate do
        edition = public_send(association)
        next unless edition && track && album

        # LINE MUSIC の専用親変更と並行して、古い親へ曲を追加するのを防ぐ。
        parent_id = if edition.is_a?(LineMusicAlbum)
                      LineMusicAlbum.unscoped.lock('FOR SHARE').where(id: edition.id).pick(:album_id)
                    else
                      edition.album_id
                    end
        errors.add(association, 'の親アルバムが一致しません') if parent_id != album_id
        errors.add(:track, 'のJANがアルバムと一致しません') if track.jan_code != album.jan_code
      end
    end
  end
end
