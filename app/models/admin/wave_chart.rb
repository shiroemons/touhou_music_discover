# frozen_string_literal: true

module Admin
  # 取り込みの波の図の座標。
  # 回の間隔は1日から2か月以上まであり、時間の幅で並べると近い回が重なって押し間違えるため、等間隔に並べる。
  class WaveChart
    WIDTH = 720
    HEIGHT = 256
    LEFT = 36
    SLOT_WIDTH = 50
    IDLE_WIDTH = 72
    FORECAST_WIDTH = 108
    BAR_WIDTH = 22
    TOP = 44
    BASELINE = 212
    # 付き終わった分と残りの境目が、色を見分けなくてもわかるように空ける
    SEGMENT_GAP = 2
    MAX_TICKS = 4
    TICK_BASES = [1, 2, 5].freeze
    # これ以上あいた回の間には、続けて取り込んだのではないとわかる切れ目を入れる
    QUIET_DAYS = 30

    Bar = Data.define(:wave, :x, :assigned_y, :missing_y, :quiet_before, :year) do
      def center = x + (SLOT_WIDTH / 2)
      def bar_x = center - (BAR_WIDTH / 2)
      def top = [assigned_y, missing_y].min
      def assigned_height = BASELINE - assigned_y
      def missing_height = [assigned_y - missing_y - (assigned_height.positive? ? SEGMENT_GAP : 0), 1].max
    end
    Tick = Data.define(:value, :y)

    # waves は古い回から順に渡す。
    def initialize(waves, today: Time.zone.today)
      @waves = waves
      @today = today
    end

    def bars
      @bars ||= @waves.each_with_index.map do |wave, index|
        previous = @waves[index - 1] if index.positive?
        Bar.new(
          wave:,
          x: LEFT + (index * SLOT_WIDTH),
          assigned_y: y(wave.assigned_albums_count),
          missing_y: y(wave.albums_count),
          quiet_before: previous.present? && wave.starts_at - previous.ends_at >= QUIET_DAYS.days,
          year: (wave.starts_on.year if previous&.starts_on&.year != wave.starts_on.year)
        )
      end
    end

    def ticks
      (0..(scale_max / step)).map { |index| Tick.new(value: index * step, y: y(index * step)) }
    end

    def idle_x = LEFT + (@waves.size * SLOT_WIDTH)

    def forecast_x = idle_x + (idle_days.positive? ? IDLE_WIDTH : 0)

    def idle_days
      @waves.empty? ? 0 : (@today - @waves.last.ends_at.in_time_zone.to_date).to_i
    end

    def right = WIDTH - 4

    private

    def y(value)
      (BASELINE - ((BASELINE - TOP) * value / scale_max.to_f)).round(1)
    end

    def scale_max
      @scale_max ||= (max_count / step.to_f).ceil * step
    end

    # 読み取りやすい幅のうち、目盛りが MAX_TICKS 本までに収まる最小のものを選ぶ。
    def step
      @step ||= (0..).lazy.flat_map { |exponent| TICK_BASES.map { |base| base * (10**exponent) } }
                     .find { |candidate| max_count <= candidate * MAX_TICKS }
    end

    def max_count
      @max_count ||= [@waves.map(&:albums_count).max.to_i, 1].max
    end
  end
end
