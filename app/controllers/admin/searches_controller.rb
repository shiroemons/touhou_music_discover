# frozen_string_literal: true

module Admin
  class SearchesController < BaseController
    before_action :authenticate_admin_if_configured

    def show
      @search = GlobalSearch.new(params[:q])
      record = @search.exact_record
      redirect_to admin_resource_path(record.model_name.plural, record) if record
    end
  end
end
