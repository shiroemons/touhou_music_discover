# frozen_string_literal: true

module Admin
  # 手を付けると減るアルバムを、急ぐ順に並べたもの。1 枚が複数に当てはまるときは、先に来るほうだけに出す。
  class RemainingAlbums
    Item = Data.define(:key, :jan_code, :name, :circle_name, :image_url, :missing_tracks_count, :absent_services, :href)
    Source = Data.define(:key, :resource_key, :filters) do
      def count = ListCount.for(resource_key, filters, key:)

      def scope = ListCount.scope(resource_key, filters)
    end

    SOURCES = [
      Source.new(key: :missing_circles, resource_key: 'albums', filters: { circle_status: 'missing', touhou: 'true' }),
      Source.new(key: :ytmusic_tracks, resource_key: 'ytmusic_albums', filters: { track_status: 'incomplete' }),
      Source.new(key: :line_music_replacements, resource_key: 'line_music_albums', filters: { replacement: 'available' }),
      Source.new(key: :undelivered, resource_key: 'albums', filters: { not_delivered: 'any' })
    ].index_by(&:key).freeze
    # 大きな画面でも最後の段まで埋まる枚数。名前と配信の状態を読む時間が、枚数に比例して延びる。
    LIMIT = 80

    def initialize(queue:)
      @queue = queue
    end

    def items
      @items ||= begin
        albums = Album.unscoped.where(id: targets.keys).index_by(&:id).values_at(*targets.keys)
        catalog = AlbumCatalog.new(albums, image_size: :medium)
        missing_counts = Track.missing_original_songs.where(jan_code: albums.map(&:jan_code)).group(:jan_code).count

        albums.map { |album| item(album, catalog, missing_counts) }
      end
    end

    private

    def item(album, catalog, missing_counts)
      key, href = targets.fetch(album.id)

      Item.new(
        key:, href:,
        jan_code: album.jan_code,
        name: album.display_name,
        circle_name: catalog.circle_name(album),
        image_url: catalog.image_url(album),
        missing_tracks_count: missing_counts.fetch(album.jan_code, 0),
        absent_services: StreamingService.all.select { |service| catalog.delivery(album)[service.key] == :absent }
      )
    end

    # アルバムの id => [残っている理由, 行き先]
    def targets
      @targets ||= SOURCES.values.each_with_object(originals) do |source, picked|
        break picked if picked.size >= LIMIT

        rows(source).each { |album_id, record_id| picked[album_id] ||= [source.key, routes.admin_resource_path(source.resource_key, record_id)] }
      end.first(LIMIT).to_h
    end

    def originals
      @queue.first(LIMIT).pluck(:id, :jan_code).to_h do |id, jan_code|
        [id, [:originals, routes.admin_track_original_song_assignments_path(album: jan_code)]]
      end
    end

    # 取り込みの途中のアルバムは、このあと自動でそろうことがあるため外す。
    def rows(source)
      scope = source.scope
      registered = @queue.registered(Album.unscoped)
      return registered.where(id: scope.reselect(:id).reorder(nil)).order(jan_code: :desc).limit(LIMIT).pluck(:id, :id) if source.resource_key == 'albums'

      model = scope.klass
      records = model.unscoped.where(id: scope.reselect(:id).reorder(nil)).joins(:album).merge(registered)
      records.order(*order_for(source)).limit(LIMIT).pluck(:album_id, :id)
    end

    # LINE MUSIC の差し替え候補は、1 つを複数のアルバムで取り合うことがある。片方に当てるともう片方の候補は消えるため、隣に並べて選べるようにする。
    def order_for(source)
      jan_code = Album.arel_table[:jan_code].desc
      return [jan_code] unless source.key == :line_music_replacements

      candidates = LineMusicAlbumReplacementCandidate.applicable
                                                     .where('line_music_album_replacement_candidates.line_music_album_id = line_music_albums.id')
                                                     .select('MIN(line_music_album_replacement_candidates.line_music_id)')
      [Arel.sql("(#{candidates.to_sql})"), jan_code]
    end

    def routes = Rails.application.routes.url_helpers
  end
end
