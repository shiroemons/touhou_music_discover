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

    helper_method :admin_resources, :admin_resource_groups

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

    def admin_resource_groups
      grouped_keys = {
        master: %w[originals original_songs master_artists circles],
        catalog: %w[albums tracks spotify_playlists],
        streaming: %w[
          spotify_albums spotify_tracks spotify_track_audio_features apple_music_albums apple_music_tracks
          line_music_albums line_music_tracks ytmusic_albums ytmusic_tracks
        ]
      }

      grouped_keys.filter_map do |group_key, resource_keys|
        resources = resource_keys.filter_map { |key| Admin::Resource.all.find { |resource| resource.key == key } }
        next if resources.empty?

        [group_key, resources]
      end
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
