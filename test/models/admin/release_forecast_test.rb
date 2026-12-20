# frozen_string_literal: true

require 'test_helper'

module Admin
  class ReleaseForecastTest < ActiveSupport::TestCase
    TODAY = Date.new(2026, 12, 7)

    test 'expects the next release from the days between crowded release dates' do
      release_on('2025-09-30', '2025-12-30', '2026-03-31', '2026-06-29', '2026-09-30')

      forecast = forecast_on(TODAY)

      assert_equal Date.new(2026, 12, 30), forecast.expected_on
      assert_equal Date.new(2026, 12, 29), forecast.earliest_on
      assert_equal Date.new(2027, 1, 1), forecast.latest_on
      assert_equal 4, forecast.intervals_count
      assert_equal 23, forecast.days_left(TODAY)
    end

    test 'is not shortened by small additions or by a release split over several days' do
      release_on('2025-09-30', '2025-12-30', '2026-03-31', '2026-06-29', '2026-09-30')
      expected = forecast_on(TODAY)
      release_on('2026-10-08')
      release_on('2026-11-15', albums: ReleaseForecast::MIN_ALBUMS - 1)

      assert_equal expected, forecast_on(TODAY)
    end

    test 'uses only the latest intervals' do
      release_on('2010-01-01', *(0..ReleaseForecast::INTERVALS).map { (Date.new(2024, 1, 1) + (it * 100)).iso8601 })

      forecast = forecast_on(TODAY)

      assert_equal forecast.earliest_on, forecast.latest_on
    end

    test '配信日が未取得の新譜をまとめて登録しても予測の基準日は動かない' do
      release_on('2025-09-30', '2025-12-30', '2026-03-31', '2026-06-29', '2026-09-30')
      # 日本時間では 12月30日
      travel_to(Time.utc(2026, 12, 29, 16)) { release_on(nil) }

      assert_equal Date.new(2026, 12, 30), forecast_on(Date.new(2026, 12, 31)).expected_on
    end

    test 'グラフは取得済みの配信日ごとに集計し、未確定分と未来日は予測にも含めない' do
      release_on(TODAY - 2, TODAY - 1, TODAY, TODAY + 1, nil, albums: 2)
      YtmusicAlbum.unscoped.find_by!(distributed_on: TODAY).update!(distribution_source: 'degraded')
      releases = ReleaseForecast.new(today: TODAY)

      assert_equal [[TODAY - 1, 2], [TODAY, 1]], releases.recent_days(limit: 2)
      assert_equal 3, releases.unconfirmed_count
      assert_equal 5, releases.dates_needed
    end

    test 'does not count albums added later as a new release while their release date is unknown' do
      release_on('2025-09-30', '2025-12-30', '2026-03-31', '2026-06-29', '2026-09-30')
      expected = forecast_on(TODAY)
      travel_to(Time.utc(2026, 10, 30)) { release_on(nil) }

      assert_equal expected, forecast_on(TODAY)
    end

    test 'does not forecast from a few releases or from dates in the future' do
      release_on('2025-12-30', '2026-03-31', '2026-06-29', '2026-09-30', '2026-12-30')

      assert_nil forecast_on(TODAY)
      assert_not_nil forecast_on(Date.new(2026, 12, 30))
    end

    test 'tells whether the release is still ahead, due or overdue' do
      forecast = ReleaseForecast::Forecast.new(expected_on: TODAY, earliest_on: TODAY - 5, latest_on: TODAY + 5, intervals_count: 4)

      assert_equal(%i[ahead due due overdue], [-1, 0, 5, 6].map { forecast.phase(TODAY + it) })
    end

    private

    def forecast_on(today) = ReleaseForecast.new(today:).forecast

    def release_on(*dates, albums: ReleaseForecast::MIN_ALBUMS)
      dates.each do |date|
        albums.times do
          code = SecureRandom.uuid
          YtmusicAlbum.create!(album: Album.create!(jan_code: code), browse_id: code, name: code, distributed_on: date)
        end
      end
    end
  end
end
