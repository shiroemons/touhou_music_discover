# frozen_string_literal: true

module Admin
  class OriginalUsagesController < BaseController
    # 画面で切り替えられるもの。どちらも先頭が初期表示。
    CHOICES = { by: %i[works songs], order: %i[ranked original] }.freeze

    before_action :authenticate_admin_if_configured

    def show
      @selected = CHOICES.to_h { |name, values| [name, values.find { it.to_s == params[name] } || values.first] }
      @usage = OriginalUsage.new(order: @selected[:order])
    end
  end
end
