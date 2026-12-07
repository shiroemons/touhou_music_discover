# frozen_string_literal: true

module Admin
  # 種類を決めずに探すときの検索。種類ごとに先頭だけを返し、続きは同じ語で絞った一覧に任せる。
  class GlobalSearch
    # limit はふだん見せる件数。roomy_limit は、下が空くほど大きい画面で見せる件数。
    Target = Data.define(:key, :limit, :roomy_limit, :columns)
    TARGETS = [
      Target.new(key: 'albums', limit: 8, roomy_limit: 30, columns: %i[display_name circle_name delivery]),
      Target.new(key: 'tracks', limit: 8, roomy_limit: 30, columns: %i[display_name original_song_titles]),
      Target.new(key: 'circles', limit: 5, roomy_limit: 13, columns: %i[name albums_count]),
      Target.new(key: 'original_songs', limit: 5, roomy_limit: 13, columns: %i[title arrangements_count])
    ].freeze

    Group = Data.define(:resource, :columns, :rows, :limit, :total) do
      # 大きい画面で全部見えていても、ほかの画面から続きに行けるように、ふだん見せる件数で決める。
      def more? = total > limit
    end

    attr_reader :query

    def initialize(query)
      @query = query.to_s.strip
    end

    # JAN か ISRC で1件に決まったレコード。同じ ISRC の曲は別のアルバムにも入るため、複数あれば選ばせる。
    def exact_record
      return if query.blank?

      Album.unscoped.find_by(jan_code: query) || Track.unscoped.where(isrc: query.upcase).limit(2).to_a.then { it.first if it.one? }
    end

    # 当たらなかった種類は含めない。
    def groups
      @groups ||= query.blank? ? [] : TARGETS.map { |target| group(target) }.select { |group| group.total.positive? }
    end

    private

    def group(target)
      resource = Resource.find!(target.key)
      list = resource.list
      scope = resource.search(list.scope, query)

      Group.new(
        resource:,
        columns: target.columns.map { |name| list.column(name) },
        rows: list.rows(list.sort(scope, nil, nil).limit(target.roomy_limit)),
        limit: target.limit,
        total: scope.count(:all)
      )
    end
  end
end
