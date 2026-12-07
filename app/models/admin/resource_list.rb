# frozen_string_literal: true

module Admin
  # 一覧に何を並べるか。列・既定の並び順・行の値の読み方をリソースごとに定める。
  class ResourceList
    attr_reader :columns, :views

    def self.for(resource)
      new(resource, **ResourceLists.definition(resource.key))
    end

    # views は選べる見せ方。先頭が既定になる。
    def initialize(resource, rows:, columns:, default_order:, views: %i[list])
      @model_class = resource.model_class
      @rows_class = rows
      @columns = columns
      @default_order = default_order
      @views = views
    end

    # 一覧では使わない JSON の列が1行で数百 KB になるため、読み込む列から外す。
    # default_scope は関連の JOIN を含み、読み込む列の指定が効かなくなるので使わない。
    def scope
      table = @model_class.arel_table
      light_columns = @model_class.columns.reject { |column| column.type == :jsonb }

      @model_class.unscoped.select(light_columns.map { |column| table[column.name] })
    end

    # 行の横に添える画像は小さくてよいが、ジャケットを並べる表示では粗く見える。
    def rows(records, view: :list)
      view == :covers ? @rows_class.new(records, image_size: :medium) : @rows_class.new(records)
    end

    def view(name)
      views.find { |view| view.to_s == name.to_s }
    end

    def column(name)
      columns.find { |column| column.name.to_s == name.to_s }
    end

    # 列が少ない表や、名前のすぐ隣に数字が並ぶ表。画面いっぱいに広げると、名前と数字が離れて行を目で追えない。
    def narrow?
      columns.size < 5 || columns.none? { it.size == :lg }
    end

    def sortable?(name)
      column(name)&.sortable? || false
    end

    # 同じ値が並ぶ列でもページの境目で行が重複・欠落しないよう、最後は必ず主キーで順番を決める。
    def sort(scope, name, direction)
      return scope.reorder(*default_orderings, primary_key.asc) unless sortable?(name)

      key = sort_key(column(name))
      ordering = direction.to_s == 'desc' ? key.desc.nulls_last : key.asc.nulls_last
      scope.reorder(ordering, *default_orderings, primary_key.asc)
    end

    private

    def sort_key(column)
      column.sort.respond_to?(:call) ? column.sort.call : @model_class.arel_table[column.sort]
    end

    def default_orderings = Array(@default_order.call)

    def primary_key = @model_class.arel_table[@model_class.primary_key]
  end
end
