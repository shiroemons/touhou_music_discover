# frozen_string_literal: true

# 楽曲をアルバムの曲順に並べるための ORDER BY。
# Track 自身は曲番を持たないため、配信データの曲番を決まった優先順で参照する。
module TrackAlbumOrder
  DISC_NUMBER_SERVICES = %i[spotify apple_music line_music].freeze
  TRACK_NUMBER_SERVICES = %i[spotify apple_music line_music ytmusic].freeze
  LAST_POSITION = 2_147_483_647

  class << self
    def orderings
      tracks = Track.arel_table

      [
        tracks[:jan_code].desc,
        position(:disc_number, DISC_NUMBER_SERVICES, default: 1).asc,
        position(:track_number, TRACK_NUMBER_SERVICES, default: LAST_POSITION).asc,
        tracks[:isrc].asc,
        tracks[:id].asc
      ]
    end

    private

    def position(column, services, default:)
      candidates = services.map do |service|
        tracks = StreamingCatalog.candidates(service)
        table = tracks.klass.arel_table
        position = tracks.where(table[:track_id].eq(Track.arel_table[:id])).having('COUNT(*) = 1').select(table[column].minimum)
        Arel::Nodes::Grouping.new(position.arel.ast)
      end

      Arel::Nodes::NamedFunction.new('COALESCE', [*candidates, Arel::Nodes.build_quoted(default)])
    end
  end
end
