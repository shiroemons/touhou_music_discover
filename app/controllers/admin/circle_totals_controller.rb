# frozen_string_literal: true

module Admin
  class CircleTotalsController < BaseController
    # 先頭が初期表示。
    ORDERS = %i[albums tracks].freeze

    before_action :authenticate_admin_if_configured

    def show
      @order = ORDERS.find { it.to_s == params[:order] } || ORDERS.first
      @totals = CircleTotals.new(order: @order)
    end
  end
end
