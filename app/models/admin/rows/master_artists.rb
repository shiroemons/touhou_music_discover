# frozen_string_literal: true

module Admin
  class Rows
    class MasterArtists < Rows
      # 検証を通らない一括投入で定義にない配信種別が入ると nil になる。直すための一覧まで開けなくしない。
      def streaming_type(artist) = artist.streaming_type&.then { StreamingService.find!(it).label }
    end
  end
end
