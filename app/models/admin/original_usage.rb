# frozen_string_literal: true

module Admin
  # 原作と原曲に、楽曲がどれだけ紐づいているか。
  class OriginalUsage
    TOP_SONGS_LIMIT = 50
    # 曲数は少数の原曲に偏る。等間隔に分けると、ほとんどの原曲が同じ濃さになる。
    LEVELS = [1, 10, 50, 200, 500].freeze
    RANK = ->(item) { [-item.tracks.count, item.record.code] }

    Song = Data.define(:record, :original, :tracks) do
      def level = LEVELS.count { it <= tracks.count }
    end

    Work = Data.define(:record, :tracks, :songs, :omitted_count) do
      def duplicates_only? = songs.empty? && omitted_count.positive?
    end

    Group = Data.define(:type, :works) do
      # 続き物は略称が同じで、巻数は正式名にしかない。
      def name(work)
        short_title = work.record.short_title
        return work.record.title if short_title.blank? || works.many? { it.record.short_title == short_title }

        short_title
      end
    end

    def initialize(order: :ranked)
      @order = order
    end

    # 原作はコード順（シリーズ順）、原曲は曲番順に読み込んでいるので、原曲順ではそのまま使う。
    def arrange(items) = @order == :original ? items : items.sort_by(&RANK)

    # 全楽曲を重なりなく 3 つに分ける。
    def totals
      @totals ||= [
        ListCount.for('tracks', { catalog_type: 'touhou_arrangement' }, key: :arrangements),
        ListCount.for('tracks', { catalog_type: 'original_or_other' }, key: :original_or_other),
        ListCount.for('tracks', { original_songs_count: 'none' }, key: :unassigned)
      ]
    end

    def groups
      types = Original.original_types.keys
      works.group_by { it.record.original_type }
           .sort_by { |type, _works| types.index(type) || types.size }
           .map { |type, members| Group.new(type:, works: members) }
    end

    def top_songs = songs.select { it.tracks.any? }.sort_by(&RANK).first(TOP_SONGS_LIMIT)

    # 特定の原曲を指さない項目。項目だけを抜くと、原作の曲数が押した先の件数と合わなくなるため、原作ごと分ける。
    def unspecified_songs = partitioned_works.last.flat_map(&:songs).select { it.tracks.any? }.sort_by(&RANK)

    def largest_work = works.map { it.tracks.count }.max.to_i

    def largest_song = @largest_song ||= songs.map { it.tracks.count }.max.to_i

    def empty? = largest_work.zero?

    private

    def works = partitioned_works.first

    def songs = works.flat_map(&:songs)

    def partitioned_works
      @partitioned_works ||= arrange(all_works).partition do |work|
        work.songs.none? { it.record.title.in?(Track::ORIGINAL_OR_OTHER_TITLES) }
      end
    end

    def all_works
      records = OriginalSong.order(:track_number, :code).group_by(&:original_code)
      Original.order(:code).map { |original| build_work(original, records.fetch(original.code, [])) }
    end

    # 重複扱いの原曲も、紐づけがあれば原作の曲数に入る。紐づけがないときだけ省く。
    def build_work(original, records)
      songs = records.map { Song.new(record: it, original:, tracks: list_count(:original_song, it.code, song_counts)) }
      shown, omitted = songs.partition { it.tracks.any? || !it.record.is_duplicate }

      Work.new(record: original, tracks: list_count(:original, original.code, work_counts), songs: shown, omitted_count: omitted.size)
    end

    # ListCount.for で 1 件ずつ数えると、原作と原曲の数だけ問い合わせが走る。絞り込みと同じ結合でまとめて数える。
    def list_count(filter, code, counts)
      ListCount.new(key: code, count: counts.fetch(code, 0), href: ListCount.path('tracks', { filter => code }))
    end

    def song_counts = @song_counts ||= TracksOriginalSong.group(:original_song_code).count

    def work_counts
      @work_counts ||= TracksOriginalSong.joins(:original_song).group('original_songs.original_code').distinct.count(:track_id)
    end
  end
end
