# frozen_string_literal: true

module Admin
  # 検索欄の文字列を、語ごとの LIKE パターンに分ける。すべての語に当たるものを結果とする。
  class SearchQuery
    MAX_TERMS = 5
    # 配信サービスごとに副題の波線の文字が違うため、どれで入力しても当たるよう任意の1文字として扱う。
    WAVE_DASHES = /[~〜～]/

    def initialize(text)
      @text = text.to_s
    end

    def terms
      @terms ||= @text.split(/[[:space:]]+/).compact_blank.uniq.first(MAX_TERMS)
    end

    def patterns
      terms.map { |term| "%#{ActiveRecord::Base.sanitize_sql_like(term).gsub(WAVE_DASHES, '_')}%" }
    end

    def narrow(scope, &)
      patterns.reduce(scope, &)
    end
  end
end
