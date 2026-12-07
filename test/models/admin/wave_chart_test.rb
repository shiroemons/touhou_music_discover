# frozen_string_literal: true

require 'test_helper'

module Admin
  class WaveChartTest < ActiveSupport::TestCase
    test 'places waves at even intervals whatever the days between them' do
      chart = chart_for(wave('2026-03-31', 1), wave('2026-04-02', 38), wave('2026-09-30', 36))

      assert_equal [WaveChart::SLOT_WIDTH], chart.bars.map(&:x).each_cons(2).map { |left, right| right - left }.uniq
      assert_equal [false, false, true], chart.bars.map(&:quiet_before)
    end

    test 'stacks the remaining albums on the assigned ones up to the total' do
      bar = chart_for(wave('2026-09-30', 40, missing: 10)).bars.sole

      assert_operator bar.missing_y, :<, bar.assigned_y
      assert_in_delta 3, bar.assigned_height / (bar.assigned_y - bar.missing_y), 0.01
      assert_equal bar.missing_y, bar.top
      assert_in_delta WaveChart::SEGMENT_GAP, bar.assigned_y - (bar.missing_y + bar.missing_height), 0.01
    end

    test 'picks round ticks that cover the largest wave' do
      assert_equal [0, 20, 40, 60, 80], chart_for(wave('2026-01-12', 75)).ticks.map(&:value)
      assert_equal [0, 1], chart_for(wave('2026-01-12', 1)).ticks.map(&:value)
      assert_equal [0, 100, 200, 300, 400], chart_for(wave('2026-01-12', 400)).ticks.map(&:value)
    end

    test 'counts the days without imports from the end of the last wave' do
      assert_equal 68, chart_for(wave('2026-09-30', 36)).idle_days
      assert_equal 0, WaveChart.new([]).idle_days
    end

    test 'keeps the forecast inside the chart next to the latest wave' do
      full = chart_for(*Array.new(10) { |index| wave((Date.new(2026, 1, 1) + (index * 30)).iso8601, 1) })

      assert_operator full.forecast_x + WaveChart::FORECAST_WIDTH, :<=, WaveChart::WIDTH
      assert_equal WaveChart::LEFT + WaveChart::SLOT_WIDTH, chart_for(wave('2026-12-07', 36)).forecast_x
    end

    test 'labels the year only where it changes' do
      chart = chart_for(wave('2025-12-04', 7), wave('2026-01-12', 75), wave('2026-01-20', 5))

      assert_equal [2025, 2026, nil], chart.bars.map(&:year)
    end

    private

    def chart_for(*waves) = WaveChart.new(waves, today: Date.new(2026, 12, 7))

    def wave(date, albums_count, missing: 0)
      time = Time.find_zone!('Asia/Tokyo').parse("#{date} 12:00")
      ImportWaves::Wave.new(starts_at: time, ends_at: time + 1.hour, albums_count:, missing_albums_count: missing)
    end
  end
end
