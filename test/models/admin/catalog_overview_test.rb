# frozen_string_literal: true

require 'test_helper'

module Admin
  class CatalogOverviewTest < ActiveSupport::TestCase
    include AdminHomeScenarios

    test 'counts an album missing from several services once in the total and once per service' do
      register_album('9797000000010')
      register_album('9797000000020', services: %i[spotify apple_music ytmusic])
      register_album('9797000000030', services: %i[spotify apple_music])

      gaps = CatalogOverview.new.gaps

      assert_equal 2, gaps.missing.count
      assert_equal 1, gaps.complete_count
      assert_in_delta 33.3, gaps.rate
      assert_equal({ line_music: 2, ytmusic: 1 }, gaps.services.to_h { |gap| [gap.service.key, gap.missing.count] })
    end

    test 'treats replaced Spotify albums as missing and duplicated service rows as one album' do
      album = register_album('9797000000010')
      SpotifyAlbum.unscoped.where(album:).update_all(active: false) # rubocop:disable Rails/SkipsModelValidations -- 差し替え済みの状態を直接作る
      create_service_album(:apple_music, album, [], name: 'Duplicated', apple_music_id: 'duplicated')

      assert_equal({ spotify: 1 }, CatalogOverview.new.gaps.services.to_h { |gap| [gap.service.key, gap.missing.count] })
    end

    test 'limits the waves to the recent ones in chronological order' do
      [40, 30, 20].each_with_index { |days, index| register_album("979700000001#{index}", registered_at: days.days.ago) }

      waves = CatalogOverview.new.waves(limit: 2)

      assert_equal 2, waves.size
      assert_operator waves.first.starts_at, :<, waves.last.starts_at
      assert_equal CatalogOverview.new.latest_wave, waves.last
    end

    test 'stays at zero without albums' do
      overview = CatalogOverview.new

      assert_equal 0, overview.totals.albums.count
      assert_in_delta 0.0, overview.gaps.rate
      assert_nil overview.latest_wave
    end

    test 'rejects a filter that the list does not have' do
      assert_raises(ArgumentError) { ListCount.for('albums', { unknown: 'value' }) }
    end
  end
end
