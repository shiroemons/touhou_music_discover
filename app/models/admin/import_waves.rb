# frozen_string_literal: true

module Admin
  # アルバムの取り込みを回ごとに区切る。
  # 日付で区切ると、夜をまたいだ取り込みや翌日の追加取得が別の回に割れるため、
  # 前の登録から一定時間あいたところを次の回の始まりとする。
  class ImportWaves
    GAP = 24.hours

    Wave = Data.define(:starts_at, :ends_at, :albums_count, :missing_albums_count) do
      # 回どうしは GAP より長く離れているので、開始日だけで1つに決まる。
      def key = starts_at.in_time_zone('Asia/Tokyo').to_date.iso8601

      def starts_on = starts_at.in_time_zone('Asia/Tokyo').to_date

      def assigned_albums_count = albums_count - missing_albums_count

      def cover?(time) = time.between?(starts_at, ends_at)
    end

    # 新しい回から順に返す。
    def all
      @all ||= Album.connection.select_all(sql).cast_values.map do |starts_at, ends_at, albums_count, missing_albums_count|
        Wave.new(starts_at:, ends_at:, albums_count:, missing_albums_count:)
      end
    end

    def recent(limit) = all.first(limit)

    def latest = all.first

    def find(key) = all.find { |wave| wave.key == key.to_s }

    def filter(scope, key)
      wave = find(key)
      wave ? scope.where(created_at: wave.starts_at..wave.ends_at) : scope.none
    end

    private

    def sql
      missing_jan_codes = Track.missing_original_songs.select(:jan_code).to_sql

      <<~SQL.squish
        WITH marked AS (
          SELECT jan_code, created_at,
                 CASE WHEN created_at - LAG(created_at) OVER (ORDER BY created_at) <= INTERVAL '#{GAP.to_i} seconds' THEN 0 ELSE 1 END AS starts
          FROM albums
        ), numbered AS (
          SELECT jan_code, created_at, SUM(starts) OVER (ORDER BY created_at) AS wave FROM marked
        )
        SELECT MIN(created_at), MAX(created_at), COUNT(*),
               COUNT(*) FILTER (WHERE jan_code IN (#{missing_jan_codes}))
        FROM numbered GROUP BY wave ORDER BY wave DESC
      SQL
    end
  end
end
