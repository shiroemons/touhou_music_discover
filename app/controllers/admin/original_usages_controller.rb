# frozen_string_literal: true

module Admin
  class OriginalUsagesController < BaseController
    before_action :authenticate_admin_if_configured

    def show
      @usage = OriginalUsage.new
      @by = params[:by] == 'songs' ? :songs : :works
    end
  end
end
