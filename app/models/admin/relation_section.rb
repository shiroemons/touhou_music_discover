# frozen_string_literal: true

module Admin
  class RelationSection
    # 数百件になる関連は、同じ条件で絞り込んだ一覧へ渡し、詳細には先頭だけを出す。
    # キーは「リソース, 関連」、値は行き先の一覧の絞り込み。
    LIST_FILTERS = { %w[circles albums] => 'circle', %w[original_songs tracks] => 'original_song' }.freeze
    PREVIEW_LIMIT = 20
    # 下が空くほど大きい画面で見せる件数。幅 3000px・高さ 1650px の画面で、ジャケットが 4 段並ぶ。
    ROOMY_LIMIT = 56

    attr_reader :resource_config, :record, :reflection

    delegate :name, :macro, to: :reflection

    def initialize(resource_config:, record:, reflection:)
      @resource_config = resource_config
      @record = record
      @reflection = reflection
    end

    def label
      I18n.t("admin.relations.labels.#{name}", default: name.to_s.humanize)
    end

    def associated_resource
      Admin::Resource.find_by_model_class(reflection.klass)
    rescue NameError
      nil
    end

    def collection?
      macro.in?(%i[has_many has_and_belongs_to_many])
    end

    def editable?
      collection? && through? && associated_resource.present?
    end

    def through?
      reflection.respond_to?(:through_reflection) && reflection.through_reflection.present?
    end

    def records
      return Array(record.public_send(name)).compact unless collection?
      return record.public_send(name) unless listed?

      @records ||= preview_records
    end

    def count
      value = record.public_send(name)
      collection? ? value.count : Array(value).compact.size
    end

    def empty?
      count.zero?
    end

    # 大きい画面で全部見えていても、ほかの画面から続きに行けるように、ふだん見せる件数で決める。
    def more?
      listed? && count > PREVIEW_LIMIT
    end

    # 大きい画面でだけ見せる、続きの分か。
    def roomy?(index) = listed? && index >= PREVIEW_LIMIT

    def covers? = listed? && reflection.klass == Album

    def cover_url(album)
      @cover_urls ||= CoverImages.for_albums(records.map(&:id), size: :medium)
      @cover_urls[album.id]
    end

    def list_filters = { LIST_FILTERS.fetch(list_key) => record.id }

    private

    def list_key = [resource_config.key, name.to_s]

    def listed? = LIST_FILTERS.key?(list_key)

    # 行の値を作る過程で表示名がまとめて解決されるため、画面側で1件ずつ引かずに済む。
    def preview_records
      list = associated_resource.list
      scope = associated_resource.filter(list.scope, list_filters)
      list.rows(list.sort(scope, nil, nil).limit(ROOMY_LIMIT)).records
    end
  end
end
