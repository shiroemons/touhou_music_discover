# frozen_string_literal: true

module Admin
  # 新譜がまとまって配信された日の間隔から、次の新譜の時期を見込む。
  # 取り込みの間隔は使わない。取りこぼしを後から足した回が混ざり、実際よりずっと短く出るため。
  class ReleaseForecast
    # 同じ日にこれ以上配信されたら、個別の配信ではなく新譜の回とみなす
    MIN_ALBUMS = 20
    # 分けて出た新譜で間隔が短くならないよう、近い配信日は同じ回にまとめる。
    SAME_RELEASE_DAYS = 45
    INTERVALS = 8
    # これより少ない実績では、幅が偶然に左右されるので見込みを出さない
    MIN_INTERVALS = 4

    Forecast = Data.define(:expected_on, :earliest_on, :latest_on, :intervals_count) do
      def phase(today)
        return :ahead if today < expected_on

        today > latest_on ? :overdue : :due
      end

      def days_left(today) = (expected_on - today).to_i
    end

    def initialize(today: Time.zone.today)
      @today = today
    end

    # 実績が足りないときは nil。
    def forecast
      return if intervals.size < MIN_INTERVALS

      last = release_dates.last
      Forecast.new(
        expected_on: last + median(intervals),
        earliest_on: last + intervals.min,
        latest_on: last + intervals.max,
        intervals_count: intervals.size
      )
    end

    def recent_days(limit: 10)
      daily_counts.to_a.last(limit)
    end

    def unconfirmed_count
      @unconfirmed_count ||= YtmusicAlbum.unscoped.count - confirmed_counts.values.sum
    end

    def release_dates
      @release_dates ||= daily_counts.filter_map { |date, count| date if count >= MIN_ALBUMS }
                                     .slice_when { |previous, following| following - previous > SAME_RELEASE_DAYS }.map(&:first)
    end

    def dates_needed = [MIN_INTERVALS + 1 - release_dates.size, 0].max

    private

    def intervals
      @intervals ||= release_dates.each_cons(2).map { |previous, following| (following - previous).to_i }.last(INTERVALS)
    end

    def daily_counts
      @daily_counts ||= confirmed_counts.select { |date, _| date <= @today }
    end

    # 取得途中の暫定日も除き、グラフと予測で同じ配信日を使う。
    def confirmed_counts
      @confirmed_counts ||= YtmusicAlbum.unscoped.where.not(id: YtmusicAlbum.unscoped.distribution_missing.select(:id))
                                        .group(:distributed_on).order(:distributed_on).count
    end

    def median(values)
      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : ((sorted[middle - 1] + sorted[middle]) / 2.0).round
    end
  end
end
