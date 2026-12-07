# frozen_string_literal: true

module Admin
  module ResourceLists
    # 配信サービスごとのデータの一覧。アルバムと楽曲は4サービスで同じ並びにする。
    module Streaming
      class << self
        def albums(service)
          model_class = service.album_class
          date_column = service.key == :ytmusic ? :distributed_on : :release_date

          {
            rows: Rows::StreamingAlbums,
            default_order: -> { SortKeys.streaming_jan_code(model_class).desc.nulls_last },
            columns: [
              Column.new(name: :name, type: :title, size: :fill, image: true, sort: :name),
              Column.new(name: :circle_name, size: :lg, sort: -> { SortKeys.streaming_circle_name(model_class) }),
              Column.new(name: :tracks_ratio, type: :ratio, size: :sm),
              Column.new(name: date_column, type: :date, sort: date_column, hide: :md),
              Column.new(name: :external_url, type: :link, size: :xs)
            ]
          }
        end

        def tracks(service)
          model_class = service.track_class
          positions = %w[disc_number track_number] & model_class.column_names

          {
            rows: Rows::StreamingTracks,
            default_order: lambda {
              [SortKeys.streaming_jan_code(model_class).desc.nulls_last, *positions.map { |name| model_class.arel_table[name].asc.nulls_last }]
            },
            columns: [
              Column.new(name: :name, type: :title, size: :fill, sort: :name),
              Column.new(name: :circle_name, size: :lg, sort: -> { SortKeys.streaming_circle_name(model_class) }),
              Column.new(name: :track_number, type: :number, size: :sm, hide: :sm),
              Column.new(name: :isrc, type: :code, hide: :md),
              Column.new(name: :external_url, type: :link, size: :xs)
            ]
          }
        end

        def audio_features
          {
            rows: Rows::AudioFeatures,
            default_order: -> { SortKeys.audio_feature_position },
            columns: [
              Column.new(name: :name, type: :title, size: :fill),
              *%i[tempo energy danceability valence loudness].map { |name| Column.new(name:, type: :number, size: :sm, sort: name) }
            ]
          }
        end

        def playlists
          table = SpotifyPlaylist.arel_table

          {
            rows: Rows::Playlists,
            default_order: -> { [table[:original_song_code].asc.nulls_last, table[:name].asc] },
            columns: [
              Column.new(name: :name, type: :title, size: :fill, sort: :name),
              Column.new(name: :total, type: :number, size: :sm, sort: :total),
              Column.new(name: :followers, type: :number, size: :sm, sort: :followers),
              Column.new(name: :synced_at, type: :date, sort: :synced_at, hide: :md),
              Column.new(name: :external_url, type: :link, size: :xs)
            ]
          }
        end
      end
    end
  end
end
