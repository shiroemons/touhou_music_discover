# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'
require_relative '../test_helper'
require 'capybara/rails'

class AdminRegressionCheck < ActiveSupport::TestCase
  include AdminCatalogFactory

  test 'pasted original songs survive saving and reloading in a browser' do
    album = create_catalog_album('9777777770933', tracks: 3, services: [:spotify])
    song_a = create_admin_original_song('BROWSER-SONG-A', title: 'Browser Regression Song A')
    song_b = create_admin_original_song('BROWSER-SONG-B', title: 'Browser Regression Song B')
    song_c = create_admin_original_song('BROWSER-SONG-C', title: 'Browser Regression Song C')
    tracks = album.tracks.in_album_order.to_a
    tracks.fetch(1).original_songs << song_b

    # Rails テストと同じトランザクション・WebMock 制約で実際のページを配信する。
    server = Capybara::Server.new(Rails.application).boot
    env = {
      'BROWSER_TEST_BASE_URL' => server.base_url,
      'BROWSER_TEST_ALBUM_PATH' => "/admin/track_original_song_assignments?album=#{album.jan_code}"
    }

    assert system(env, 'yarn', 'test:browser')
    assigned_codes = tracks.map { |track| track.reload.original_songs.pluck(:code) }

    assert_equal [[song_a.code], [song_b.code], [song_c.code]], assigned_codes
  end
end
