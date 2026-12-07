# frozen_string_literal: true

module Admin
  # アルバム ID から、表示用につないだサークル名をまとめて引く。
  module CircleNames
    def self.for(album_ids)
      CirclesAlbum.where(album_id: album_ids.compact.uniq).joins(:circle).order(:created_at)
                  .pluck(:album_id, 'circles.name')
                  .group_by(&:first)
                  .transform_values { |rows| rows.map(&:last).join(' / ') }
    end
  end
end
