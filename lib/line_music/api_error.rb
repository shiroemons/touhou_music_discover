# frozen_string_literal: true

module LineMusic
  class ApiError < StandardError
    attr_reader :status

    def initialize(status)
      @status = status
      super("LINE MUSIC HTTP #{status}: 応答の取得に失敗したか形式が不正です")
    end
  end
end
