# frozen_string_literal: true

module Spotify
  class PlaylistUpdatesController < ApplicationController
    around_action :use_japan_time_zone

    def index
      # 「戻る」で、更新を始める前の画面をブラウザーのキャッシュから出さない。
      no_store
      @overview = PlaylistOverview.new(session[:user_id])
    end

    private

    def use_japan_time_zone(&)
      Time.use_zone(SpotifyRateLimit::DISPLAY_TIME_ZONE, &)
    end
  end
end
