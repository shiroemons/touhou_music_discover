# frozen_string_literal: true

Rails.application.routes.draw do
  get 'up' => 'rails/health#show', as: :rails_health_check

  namespace :admin do
    root to: 'dashboard#show'
    get 'search', to: 'searches#show', as: :search
    # 原曲付けに統合した画面。保存済みのブックマークから開けるように残す。
    get 'original_song_missing_albums', to: redirect { |_params, request|
      ['/admin/track_original_song_assignments', request.query_parameters.slice('q').compact_blank.to_query.presence].compact.join('?')
    }
    get 'track_original_song_assignments', to: 'original_song_assignments#index', as: :track_original_song_assignments
    patch 'track_original_song_assignments', to: 'original_song_assignments#update'
    get 'track_original_song_assignments/album/:jan_code', to: 'original_song_assignments#album', as: :track_original_song_assignment_album
    get 'track_original_song_assignments/following', to: 'original_song_assignments#following', as: :following_track_original_song_assignments
    get 'track_original_song_assignments/options', to: 'original_song_assignments#options', as: :track_original_song_assignment_options
    post 'track_original_song_assignments/resolve', to: 'original_song_assignments#resolve', as: :resolve_track_original_song_assignments
    get 'original_usage', to: 'original_usages#show', as: :original_usage
    get 'circle_totals', to: 'circle_totals#show', as: :circle_totals
    post 'algolia_export', to: 'dashboard#record_algolia_export', as: :algolia_export

    constraints resource: Admin::Resource.route_constraint do
      get ':resource', to: 'resources#index', as: :resources
      post ':resource', to: 'resources#create'
      get ':resource/new', to: 'resources#new', as: :new_resource
      get ':resource/actions/:action_key', to: 'actions#new', as: :resource_action
      post ':resource/actions/:action_key', to: 'actions#create'
      get ':resource/actions/:action_key/runs/:run_id', to: 'actions#show', as: :resource_action_run
      get ':resource/actions/:action_key/runs/:run_id/progress', to: 'actions#progress', as: :resource_action_run_progress
      get ':resource/:id/actions/:action_key', to: 'actions#new', as: :member_resource_action
      post ':resource/:id/actions/:action_key/preview', to: 'actions#preview', as: :member_resource_action_preview
      post ':resource/:id/actions/:action_key', to: 'actions#create'
      get ':resource/:id/actions/:action_key/runs/:run_id', to: 'actions#show', as: :member_resource_action_run
      get ':resource/:id/actions/:action_key/runs/:run_id/progress', to: 'actions#progress', as: :member_resource_action_run_progress
      get ':resource/association_options/:attribute', to: 'association_options#index', as: :resource_association_options
      post ':resource/:id/relations/:association', to: 'relations#create', as: :resource_relation
      delete ':resource/:id/relations/:association/:related_id', to: 'relations#destroy', as: :resource_relation_record
      get ':resource/:id', to: 'resources#show', as: :resource
      get ':resource/:id/edit', to: 'resources#edit', as: :edit_resource
      patch ':resource/:id', to: 'resources#update'
      delete ':resource/:id', to: 'resources#destroy'
    end
  end

  # ブラウザーが覚え続ける 301 にすると、同じポートで動かした別のアプリのトップまで転送される。
  root to: redirect('/admin', status: 302)
  get '/albums', to: 'albums#index'

  get '/auth/:provider/callback', to: 'sessions#create'
  delete '/logout', to: 'sessions#destroy'

  namespace :spotify do
    get 'playlist_updates', to: 'playlist_updates#index'
    get 'playlists', to: 'playlists#index'
    post 'playlists/create', to: 'playlists#create'
    get 'playlists/progress', to: 'playlists#progress'
    get 'playlists/progress_stream', to: 'playlists#progress_stream'
    get 'playlists/original_songs', to: 'playlists#original_songs'
    delete 'playlists/cache', to: 'playlists#clear_cache', as: :clear_playlists_cache
    post 'playlists/:id/sync', to: 'playlists#sync_single', as: :playlist_sync
    post 'playlists/refresh_counts', to: 'playlists#refresh_counts'
    get 'playlists/refresh_counts_stream', to: 'playlists#refresh_counts_stream'
  end

  # 統合テストから session[:user_id] を設定するためのルート。test 環境限定。
  if Rails.env.test?
    post '/test_login', to: lambda { |env|
      req = ActionDispatch::Request.new(env)
      req.session[:user_id] = req.params[:user_id]
      [302, { 'location' => '/' }, []]
    }
  end
end
