# frozen_string_literal: true

# JAN と ISRC を提供するサービス用。版の取り違えを内部楽曲の作成前に検出する。
class StreamingTrackImport
  def self.save(edition, association, identity, isrc, attributes)
    return if edition.album_id.blank? || identity.values.first.blank? || isrc.blank?
    return if attributes.values_at(:name, :url).any?(&:blank?)
    return unless attributes.values_at(:disc_number, :track_number, :duration_ms).all? { it.to_i.positive? }

    edition.with_lock do
      next if edition.is_a?(AppleMusicAlbum) && edition.rejected?

      # 別版に取り違えた既存行の付け替えは、履歴や Audio Features を維持する修復処理に委ねる。
      next if edition.is_a?(SpotifyAlbum) && SpotifyTrack.unscoped.where(identity).where.not(spotify_album_id: edition.id).exists?

      row = association.find_or_initialize_by(identity)
      if row.persisted?
        next if row.album_id != edition.album_id || row.track.jan_code != edition.jan_code || row.isrc != isrc
        next if row.is_a?(SpotifyTrack) && !row.matching_album?(edition)
      else
        row.album = edition.album
        row.track = Track.find_or_create_by!(jan_code: edition.jan_code, isrc:)
      end
      row.update!(attributes.merge(label: edition.label))
      row
    end
  end

  def self.complete?(edition, tracks, id_key, known_ids)
    return false unless edition.total_tracks.to_i.positive? && tracks.size == edition.total_tracks
    return false if tracks.map(&:track_id).uniq.size != tracks.size

    ids = tracks.map { it.public_send(id_key) }
    return false if ids.any?(&:blank?) || ids.uniq.size != ids.size || ids.first(known_ids.size) != known_ids

    valid = tracks.all? do |row|
      row.album_id == edition.album_id && row.track&.jan_code == edition.jan_code && row.isrc.present? &&
        row.name.present? && row.url.present? && row.payload.is_a?(Hash) && yield(row)
    end
    return false unless valid

    discs = tracks.group_by(&:disc_number)
    return false unless discs.keys.compact.sort == (1..discs.size).to_a

    contiguous = ->(rows) { rows.map(&:track_number) == (1..rows.size).to_a }
    contiguous.call(tracks) || discs.values.all?(&contiguous)
  end
end
