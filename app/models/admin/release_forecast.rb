# frozen_string_literal: true

module Admin
  # 新譜がまとまって配信された日の間隔から、次の新譜の時期を見込む。
  # 取り込みの間隔は使わない。取りこぼしを後から足した回が混ざり、実際よりずっと短く出るため。
  class ReleaseForecast
    # 同じ日にこれ以上配信されたら、個別の配信ではなく新譜の回とみなす
    MIN_ALBUMS = 20
    # 分けて出た新譜と、配信日をまだ取っていない取りこぼしの追加は、前の回に含める。新譜の間隔は2か月より短くならない。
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

    private

    def intervals
      @intervals ||= release_dates.each_cons(2).map { |previous, following| (following - previous).to_i }.last(INTERVALS)
    end

    def release_dates
      @release_dates ||= crowded_dates.slice_when { |previous, following| following - previous > SAME_RELEASE_DAYS }.map(&:first)
    end

    # 取り込んだ直後は配信日がまだない。空のまま除くと、新譜を取り込んでも見込みが前の回のまま残るため、登録日で代える。
    def crowded_dates
      date = Arel.sql("COALESCE(distributed_on, (created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Asia/Tokyo')::date)")
      YtmusicAlbum.unscoped.group(date).having(Arel.star.count.gteq(MIN_ALBUMS)).pluck(date).select { it <= @today }.sort
    end

    def median(values)
      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : ((sorted[middle - 1] + sorted[middle]) / 2.0).round
    end
  end
end
