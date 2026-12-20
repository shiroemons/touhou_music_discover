# frozen_string_literal: true

class TouhouFlagUpdate
  def self.call(dry_run: false, &progress)
    changes = 0
    Album.includes(tracks: :original_songs).find_each do |album|
      decisions = album.tracks.index_with { |track| judge(track.original_songs) }
      # 未設定の曲があれば、作品全体を非東方と決めつけない。プレビューも変更後の曲から集計する。
      decisions[album] = decisions.values.any? if decisions.any? && decisions.values.none?(&:nil?)
      pending = decisions.reject { |record, value| value.nil? || record.is_touhou == value }
      changes += pending.size
      Album.transaction { pending.each { |record, is_touhou| record.update!(is_touhou:) } } if !dry_run && pending.any?
      progress&.call(album.jan_code, album.tracks.size + 1)
    end
    changes
  end

  def self.judge(songs)
    return if songs.empty?

    original, other = Track::ORIGINAL_OR_OTHER_TITLES
    songs.none? { it.title == original } && songs.any? { it.title != other }
  end
  private_class_method :judge
end
