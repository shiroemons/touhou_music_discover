# frozen_string_literal: true

module Admin
  class Rows
    class MasterArtists < Rows
      def streaming_type(artist) = StreamingService.find!(artist.streaming_type).label
    end
  end
end
