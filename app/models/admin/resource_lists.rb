# frozen_string_literal: true

module Admin
  # リソースごとの一覧の定義。
  module ResourceLists
    class << self
      def definition(key)
        service = StreamingService.all.find { |candidate| key.in?([candidate.albums_resource, candidate.tracks_resource]) }
        return key == service.albums_resource ? Streaming.albums(service) : Streaming.tracks(service) if service

        case key
        when 'spotify_track_audio_features' then Streaming.audio_features
        when 'spotify_playlists' then Streaming.playlists
        else public_send(key)
        end
      end

      def albums
        {
          rows: Rows::Albums,
          views: %i[list covers releases],
          default_order: -> { Album.arel_table[:jan_code].desc },
          columns: [
            column(:display_name, type: :title, size: :fill, image: true),
            column(:circle_name, size: :lg, sort: -> { SortKeys.album_circle_name }),
            column(:delivery, type: :delivery, size: :sm),
            column(:tracks_count, type: :number, size: :sm, sort: -> { SortKeys.album_tracks_count }, hide: :sm),
            column(:missing_original_songs_count, type: :missing, sort: -> { SortKeys.album_missing_original_songs_count }),
            column(:distributed_on, type: :date, sort: -> { SortKeys.album_distributed_on }, hide: :md)
          ]
        }
      end

      def tracks
        {
          rows: Rows::Tracks,
          default_order: -> { TrackAlbumOrder.orderings },
          columns: [
            column(:display_name, type: :title, size: :fill, image: true),
            column(:circle_name, size: :lg, hide: :md),
            column(:original_song_titles, type: :songs, size: :lg),
            column(:delivery, type: :delivery, size: :sm),
            column(:isrc, type: :code, sort: :isrc, hide: :md),
            column(:distributed_on, type: :date, sort: -> { SortKeys.track_distributed_on }, hide: :md)
          ]
        }
      end

      def circles
        {
          rows: Rows::Circles,
          default_order: -> { [SortKeys.circle_albums_count.desc, Circle.arel_table[:name].asc] },
          columns: [
            column(:name, type: :title, size: :fill, sort: :name),
            column(:albums_count, type: :number, sort: -> { SortKeys.circle_albums_count }, to: %w[albums circle]),
            column(:latest_distributed_on, type: :date, sort: -> { SortKeys.circle_latest_distributed_on }),
            column(:created_at, type: :date, sort: :created_at, hide: :sm)
          ]
        }
      end

      def originals
        {
          rows: Rows::Originals,
          default_order: -> { Original.arel_table[:code].asc },
          columns: [
            column(:title, type: :title, size: :fill, sort: :title),
            column(:original_type_label, size: :lg, sort: :original_type),
            column(:original_songs_count, type: :number, size: :sm, sort: -> { SortKeys.original_songs_count }, to: %w[original_songs original]),
            column(:code, type: :code, sort: :code, hide: :sm)
          ]
        }
      end

      def original_songs
        {
          rows: Rows::OriginalSongs,
          default_order: -> { OriginalSong.arel_table[:code].asc },
          columns: [
            column(:title, type: :title, size: :fill, sort: :title),
            column(:composer, size: :lg, sort: :composer, hide: :md),
            column(:arrangements_count, type: :number, sort: -> { SortKeys.original_song_arrangements_count }, to: %w[tracks original_song]),
            column(:code, type: :code, sort: :code, hide: :sm)
          ]
        }
      end

      def master_artists
        {
          rows: Rows::MasterArtists,
          default_order: -> { MasterArtist.arel_table[:name].asc },
          columns: [
            column(:name, type: :title, size: :fill, sort: :name),
            column(:streaming_type, sort: :streaming_type),
            column(:key, type: :code, size: :lg, sort: :key)
          ]
        }
      end

      private

      def column(name, **) = Column.new(name:, **)
    end
  end
end
