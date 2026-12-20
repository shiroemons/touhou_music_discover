# frozen_string_literal: true

class CircleAssignmentService
  STREAMING_ALBUM_ASSOCIATIONS = %i[spotify_album apple_music_album line_music_album].freeze

  def assign_missing(progress_callback: nil, dry_run: false)
    processed_count = 0
    assigned_count = 0

    albums = Album.missing_circles
    total = albums.count if progress_callback
    albums.preload(:circles, *STREAMING_ALBUM_ASSOCIATIONS).find_each do |album|
      processed_count += 1
      assigned_count += 1 if assign(album, dry_run:).positive?
      progress_callback&.call(current: processed_count, total:, message: "サークルを設定中（#{assigned_count}件設定済み）")
    end

    {
      processed: processed_count,
      assigned: assigned_count,
      unassigned: processed_count - assigned_count
    }
  end

  def assign(album, dry_run: false)
    names = circle_names_for(album)
    candidates = Circle.where(name: names).index_by(&:name).values_at(*names).compact
    candidates = Circle.where(name: Circle::JAN_TO_CIRCLE[album.jan_code]).to_a if candidates.empty? && album.circles.empty?
    additions = candidates - album.circles.to_a
    album.circles.concat(additions) unless dry_run || additions.empty?
    candidates.size
  end

  private

  def circle_names_for(album)
    streaming_artist_names(album)
      .flat_map { |artist_name| circle_names_from_artist_name(artist_name) }
      .uniq
  end

  def streaming_artist_names(album)
    STREAMING_ALBUM_ASSOCIATIONS.filter_map do |association|
      album.public_send(association)&.artist_name.presence
    end
  end

  def circle_names_from_artist_name(artist_name)
    artist_name
      .delete_prefix('ZUN / ')
      .split(' / ')
      .flat_map { |artist| circle_names_from_streaming_artist(artist.strip) }
      .compact_blank
  end

  def circle_names_from_streaming_artist(artist_name)
    Circle::SPOTIFY_ARTIST_TO_CIRCLE[artist_name].presence || artist_name
  end
end
