# frozen_string_literal: true

module Admin
  # 一覧の1ページ分の値。列の名前のメソッドがあればそれを、なければレコードの属性を返す。
  # 行ごとに関連をたどると問い合わせが行数に比例するため、必要な値はページ単位でまとめて読む。
  class Rows
    attr_reader :records

    def initialize(records)
      @records = records.to_a
    end

    def value(record, name)
      respond_to?(name) ? public_send(name, record) : record.public_send(name)
    end

    def sub(_record) = nil

    def image_url(_record) = nil
  end
end
