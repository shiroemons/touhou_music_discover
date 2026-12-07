# frozen_string_literal: true

module Admin
  class BaseController < ApplicationController
    include Pagy::Method

    layout 'admin'
    helper Admin::IconsHelper
    before_action :set_spotify_rate_limit_status
    around_action :switch_admin_locale
    around_action :use_admin_time_zone

    # 管理画面の時刻は日本時間で読むため。アプリ全体の time_zone は UTC のままにして、
    # 保存値や管理画面以外の表示には影響させない。
    ADMIN_TIME_ZONE = 'Asia/Tokyo'

    helper_method :admin_resources

    private

    def set_spotify_rate_limit_status
      @spotify_rate_limit_status = SpotifyRateLimit.current
    end

    def switch_admin_locale(&)
      I18n.with_locale(:ja, &)
    end

    def use_admin_time_zone(&)
      Time.use_zone(ADMIN_TIME_ZONE, &)
    end

    def admin_resources
      Admin::Resource.all
    end

    def authenticate_admin_if_configured
      return if Rails.application.config.x.admin_auth_disabled == true

      username = ENV.fetch('ADMIN_USERNAME', nil)
      password = ENV.fetch('ADMIN_PASSWORD', nil)

      authenticate_or_request_with_http_basic('Admin') do |provided_username, provided_password|
        username.present? && password.present? &&
          (
            ActiveSupport::SecurityUtils.secure_compare(provided_username, username) &
              ActiveSupport::SecurityUtils.secure_compare(provided_password, password)
          )
      end
    end
  end
end
