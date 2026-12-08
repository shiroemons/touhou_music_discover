# frozen_string_literal: true

module Admin
  # サークルごとのアルバム数と楽曲数。
  class CircleTotals
    # 数は少数のサークルに偏る。等間隔に分けると、ほとんどのサークルが同じ区分に入る。
    FLOORS = { albums: [50, 20, 10, 5, 2, 1], tracks: [500, 200, 100, 50, 20, 1, 0] }.freeze

    Entry = Data.define(:record, :albums, :tracks)
    # upto は区分の上限。いちばん上の区分にはない。
    Group = Data.define(:from, :upto, :entries)

    delegate :empty?, to: :entries

    def initialize(order: :albums)
      @order = order
    end

    def totals
      @totals ||= [
        ListCount.for('circles'),
        ListCount.for('albums'),
        ListCount.for('tracks'),
        ListCount.for('albums', { circle_status: 'missing' }, key: :missing_circles)
      ]
    end

    def groups
      floors = FLOORS.fetch(@order)
      entries.group_by { |entry| floors.find { it <= amount(entry) } }.map do |from, members|
        index = floors.index(from)
        Group.new(from:, upto: (floors[index - 1] - 1 if index.positive?), entries: members)
      end
    end

    # 同じ数なら同じ順位にする。
    def rank(entry)
      @ranks ||= entries.each_with_index.with_object({}) { |(member, index), ranks| ranks[amount(member)] ||= index + 1 }
      @ranks.fetch(amount(entry))
    end

    def largest(measure) = entries.map { it.public_send(measure).count }.max.to_i

    def without_albums = partitioned_entries.last.map(&:record)

    private

    def amount(entry) = entry.public_send(@order).count

    def entries = partitioned_entries.first

    def partitioned_entries
      @partitioned_entries ||= begin
        other = (FLOORS.keys - [@order]).first
        all_entries.sort_by { [-amount(it), -it.public_send(other).count, it.record.name] }.partition { it.albums.any? }
      end
    end

    # ListCount.for で 1 件ずつ数えると、サークルの数だけ問い合わせが走る。絞り込みと同じ結合でまとめて数える。
    def all_entries
      albums = CirclesAlbum.group(:circle_id).count
      tracks = CirclesAlbum.joins(album: :tracks).group(:circle_id).count
      Circle.all.map do |circle|
        Entry.new(record: circle, albums: list_count(:albums, circle, albums), tracks: list_count(:tracks, circle, tracks))
      end
    end

    def list_count(resource_key, circle, counts)
      ListCount.new(key: resource_key, count: counts.fetch(circle.id, 0), href: ListCount.path(resource_key, { circle: circle.id }))
    end
  end
end
