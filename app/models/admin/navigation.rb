# frozen_string_literal: true

module Admin
  # サイドバーとタブの定義と、現在地の決め方。
  # どの画面（一覧・詳細・編集・アクション）でも同じ規則で現在地を付けるため、ビューから切り離している。
  class Navigation
    Item = Data.define(:key, :label_key, :path, :current, :badge)
    Tab = Data.define(:key, :label_key, :path, :current)

    # 一覧のタブの後ろに、同じものをグラフで見るタブを置くセクション。
    CHART_SECTIONS = {
      circles: { resources: %w[circles], chart: :circle_totals, controller: 'circle_totals' },
      originals: { resources: %w[original_songs originals], chart: :original_usage, controller: 'original_usages' }
    }.freeze

    # 配信データの 1 段目はサービス、2 段目はそのサービスのリソース。
    STREAMING_TABS = [
      {
        key: :spotify, label_key: 'admin.navigation.tabs.spotify',
        resources: {
          albums: 'spotify_albums', tracks: 'spotify_tracks',
          audio_features: 'spotify_track_audio_features', playlists: 'spotify_playlists'
        }
      },
      {
        key: :apple_music, label_key: 'admin.navigation.tabs.apple_music',
        resources: { albums: 'apple_music_albums', tracks: 'apple_music_tracks' }
      },
      {
        key: :ytmusic, label_key: 'admin.navigation.tabs.ytmusic',
        resources: { albums: 'ytmusic_albums', tracks: 'ytmusic_tracks' }
      },
      {
        key: :line_music, label_key: 'admin.navigation.tabs.line_music',
        resources: { albums: 'line_music_albums', tracks: 'line_music_tracks' }
      },
      {
        key: :artists, label_key: 'admin.navigation.tabs.artists',
        resources: { artists: 'master_artists' }
      }
    ].freeze

    SECOND_TIER_LABEL_KEYS = {
      albums: 'admin.navigation.tabs.albums',
      tracks: 'admin.navigation.tabs.tracks',
      audio_features: 'admin.navigation.tabs.audio_features',
      playlists: 'admin.navigation.tabs.playlists',
      artists: 'admin.navigation.tabs.artists'
    }.freeze

    RESOURCE_SECTIONS = {
      'albums' => :albums,
      'tracks' => :tracks,
      'circles' => :circles,
      'original_songs' => :originals,
      'originals' => :originals
    }.freeze

    ASSIGNMENT_CONTROLLER = 'original_song_assignments'
    ASSIGNMENT_ACTION_KEYS = %w[auto_assign_original_songs].freeze

    def initialize(controller_name:, resource_key: nil, action_key: nil, original_song_count: 0)
      @controller_name = controller_name.to_s
      @resource_key = resource_key.to_s.presence
      @action_key = action_key.to_s.presence
      @original_song_count = original_song_count.to_i
    end

    # 現在地のセクション。サイドバーのどの項目を現在地にするかを決める。
    def section
      @section ||= if @controller_name == 'dashboard'
                     :home
                   elsif @controller_name == ASSIGNMENT_CONTROLLER || assignment_action?
                     :assignments
                   elsif chart_section
                     chart_section
                   elsif @resource_key
                     RESOURCE_SECTIONS.fetch(@resource_key, :streaming)
                   end
    end

    def items
      [
        item(:home, 'admin.navigation.items.home', routes.admin_root_path),
        item(:assignments, 'admin.navigation.items.assignments', routes.admin_track_original_song_assignments_path,
             badge: (@original_song_count if @original_song_count.positive?)),
        item(:albums, 'admin.navigation.items.albums', resource_path('albums')),
        item(:tracks, 'admin.navigation.items.tracks', resource_path('tracks')),
        item(:circles, 'admin.navigation.items.circles', resource_path('circles')),
        item(:originals, 'admin.navigation.items.originals', resource_path('original_songs')),
        item(:streaming, 'admin.navigation.items.streaming', resource_path(STREAMING_TABS.first.dig(:resources, :albums)))
      ]
    end

    def playlist_sync_path
      routes.spotify_playlist_updates_path
    end

    # 画面上部の 1 段目のタブ。タブを持たないセクションでは空。
    def tabs
      case section
      when *CHART_SECTIONS.keys
        resources, chart = CHART_SECTIONS.fetch(section).values_at(:resources, :chart)
        lists = resources.map do |resource|
          Tab.new(key: resource.to_sym, label_key: "admin.navigation.tabs.#{resource}", path: resource_path(resource),
                  current: !chart_section && @resource_key == resource)
        end
        [*lists, Tab.new(key: chart, label_key: "admin.navigation.tabs.#{chart}", path: routes.public_send(:"admin_#{chart}_path"), current: chart_section.present?)]
      when :streaming
        STREAMING_TABS.map do |tab|
          Tab.new(key: tab[:key], label_key: tab[:label_key], path: resource_path(tab[:resources].values.first),
                  current: tab[:key] == streaming_service_key)
        end
      else
        []
      end
    end

    # 2 段目のタブ（配信データのサービス内のアルバム／楽曲など）。リソースが 1 つだけなら出さない。
    def sub_tabs
      return [] unless section == :streaming

      service = STREAMING_TABS.find { |tab| tab[:key] == streaming_service_key }
      return [] if service.nil? || service[:resources].size < 2

      service[:resources].map do |key, resource|
        Tab.new(key:, label_key: SECOND_TIER_LABEL_KEYS.fetch(key), path: resource_path(resource),
                current: @resource_key == resource)
      end
    end

    private

    def item(key, label_key, path, badge: nil)
      Item.new(key:, label_key:, path:, current: section == key, badge:)
    end

    # グラフの画面を開いているときの、そのセクション。
    def chart_section = CHART_SECTIONS.find { |_section, tabs| tabs[:controller] == @controller_name }&.first

    def assignment_action?
      @resource_key == 'tracks' && ASSIGNMENT_ACTION_KEYS.include?(@action_key)
    end

    def streaming_service_key
      STREAMING_TABS.find { |tab| tab[:resources].value?(@resource_key) }&.fetch(:key)
    end

    def resource_path(key)
      routes.admin_resources_path(key)
    end

    def routes
      Rails.application.routes.url_helpers
    end
  end
end
