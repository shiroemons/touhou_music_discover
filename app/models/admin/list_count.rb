# frozen_string_literal: true

module Admin
  # 一覧へのリンクと、その一覧に並ぶ件数。
  ListCount = Data.define(:key, :count, :href) do
    def self.for(resource_key, filters = {}, key: resource_key.to_sym)
      new(key:, count: scope(resource_key, filters).count(:all), href: path(resource_key, filters))
    end

    # 別の SQL で数えると、一覧の条件が変わったときに押した先の件数と食い違う。一覧の絞り込みをそのまま使う。
    def self.scope(resource_key, filters = {})
      resource = Resource.find!(resource_key)
      # 選択肢の組み立ては件数に要らず、取り込み回では問い合わせが増えるため、適用するキーだけを渡す。
      applied = filters.keys.map { |name| { attribute: name.to_s } }

      resource.filter(resource.list.scope, filters.stringify_keys, filters: applied)
    end

    def self.path(resource_key, filters = {})
      Rails.application.routes.url_helpers.admin_resources_path(resource_key, filters: filters.presence)
    end

    def any? = count.positive?
  end
end
