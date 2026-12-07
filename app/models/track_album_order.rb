# frozen_string_literal: true

# 楽曲をアルバムの曲順に並べるための ORDER BY。
# Track 自身は曲番を持たないため、配信データの曲番を決まった優先順で参照する。
module TrackAlbumOrder
  DISC_NUMBER_MODELS = %w[AppleMusicTrack LineMusicTrack SpotifyTrack].freeze
  TRACK_NUMBER_MODELS = %w[AppleMusicTrack LineMusicTrack YtmusicTrack SpotifyTrack].freeze
  LAST_POSITION = 2_147_483_647

  class << self
    def orderings
      tracks = Track.arel_table

      [
        tracks[:jan_code].desc,
        Arel.sql("#{position_sql(:disc_number, DISC_NUMBER_MODELS, default: 1)} ASC"),
        Arel.sql("#{position_sql(:track_number, TRACK_NUMBER_MODELS, default: LAST_POSITION)} ASC"),
        tracks[:isrc].asc,
        tracks[:id].asc
      ]
    end

    private

    def position_sql(column, model_names, default:)
      candidates = [active_spotify_position_sql(column)]
      candidates.concat(model_names.map { |name| streaming_position_sql(name.constantize, column) })

      "COALESCE(#{candidates.map { |sql| "(#{sql})" }.join(', ')}, #{default})"
    end

    def active_spotify_position_sql(column)
      streaming_positions(SpotifyTrack, column)
        .joins('INNER JOIN spotify_albums ON spotify_albums.id = spotify_tracks.spotify_album_id')
        .where('spotify_albums.active = TRUE')
        .to_sql
    end

    def streaming_position_sql(model_class, column)
      streaming_positions(model_class, column).to_sql
    end

    def streaming_positions(model_class, column)
      table = model_class.arel_table

      model_class.unscoped.where(table[:track_id].eq(Track.arel_table[:id])).select(table[column].minimum)
    end
  end
end
