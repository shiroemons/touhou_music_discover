# frozen_string_literal: true

module Admin
  # 一覧の列。type は値の見せ方、size は列幅、hide は画面が狭いときに隠す境目を表す。
  # sort は並べ替えに使う列名か、SQL を返す lambda。to は数から絞り込んだ一覧へ飛ぶときの行き先。
  class Column < Data.define(:name, :type, :size, :sort, :image, :hide, :to)
    TYPES = %i[title text delivery missing songs ratio number date code link].freeze
    SIZES = %i[xs sm md lg fill].freeze
    END_ALIGNED_TYPES = %i[number ratio].freeze
    DEFAULTS = { type: :text, size: :md, sort: nil, image: false, hide: nil, to: nil }.freeze

    def initialize(name:, **)
      super(name:, **DEFAULTS, **)

      raise ArgumentError, "Unknown column type: #{type}" unless TYPES.include?(type)
      raise ArgumentError, "Unknown column size: #{size}" unless SIZES.include?(size)
    end

    def sortable? = sort.present?

    def align = END_ALIGNED_TYPES.include?(type) ? :end : :start
  end
end
