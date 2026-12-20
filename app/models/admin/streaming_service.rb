# frozen_string_literal: true

module Admin
  # 管理画面で配信サービスを並べる順番・略号・対応するモデルを揃えるための定義。
  StreamingService = Data.define(:key, :label, :initial) do
    def self.all
      @all ||= [
        new(key: :spotify, label: 'Spotify', initial: 'S'),
        new(key: :apple_music, label: 'Apple Music', initial: 'A'),
        new(key: :ytmusic, label: 'YouTube Music', initial: 'Y'),
        new(key: :line_music, label: 'LINE MUSIC', initial: 'L')
      ].freeze
    end

    def self.find!(key)
      all.find { |service| service.key == key.to_sym } || raise(KeyError, "Unknown streaming service: #{key}")
    end

    def self.for_model(model_class)
      all.find { |service| model_class.name.in?([service.album_class.name, service.track_class.name]) } ||
        raise(KeyError, "Not a streaming model: #{model_class}")
    end

    def album_class = "#{key.to_s.camelize}Album".constantize
    def track_class = "#{key.to_s.camelize}Track".constantize

    def album_association = :"#{key}_album"
    def track_association = :"#{key}_tracks"
    def album_foreign_key = "#{key}_album_id"

    def albums_resource = "#{key}_albums"
    def tracks_resource = "#{key}_tracks"

    def current_albums = StreamingCatalog.albums(key)
    def current_tracks = StreamingCatalog.tracks(key)
  end
end
