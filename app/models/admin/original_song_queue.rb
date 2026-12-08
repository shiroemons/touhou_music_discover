# frozen_string_literal: true

module Admin
  # 原曲が付いていないアルバムの残りと順番。
  # ナビのバッジ、ホーム、1枚ずつの原曲付けで数え方と並びを揃えるために1か所で決める。
  class OriginalSongQueue
    # 今すぐ原曲を付けられるアルバムだけの順番。
    # 一括取得の途中は曲がそろっておらず、全曲分を貼り付けると別の曲に原曲が付くため、始まった後に登録された分を外す。
    def self.ready(active_runs: ActionRunMonitor.new.active)
      bulk_run = active_runs.find { |run| run['action_key'] == 'bulk_retrieval' }
      new(registered_before: (Time.zone.parse(bulk_run['enqueued_at']) if bulk_run))
    end

    # registered_before を渡すと、その時刻以降に登録されたアルバムを順番から外す。
    def initialize(registered_before: nil)
      @registered_before = registered_before
    end

    def tracks_count
      @tracks_count ||= Track.missing_original_songs.where(jan_code: scope.select(:jan_code)).count
    end

    def albums_count
      @albums_count ||= scope.count
    end

    def first(limit)
      scope.order(jan_code: :desc).limit(limit)
    end

    # 今のアルバムを除いた残りを、JANの降順で次に来るものから並べる。末尾まで進んだら先頭へ戻る。
    def after(jan_code)
      following_first = Album.sanitize_sql_array(['(albums.jan_code < ?) DESC', jan_code])

      scope.where.not(jan_code:).order(Arel.sql(following_first), jan_code: :desc)
    end

    # ほかに残っていなければ nil。
    def jan_code_after(jan_code)
      after(jan_code).pick(:jan_code)
    end

    # 取り込みの途中で登録されたアルバムを外す。
    def registered(albums)
      @registered_before ? albums.where(created_at: ...@registered_before) : albums
    end

    private

    def scope = registered(Album.unscoped.tracks_missing_original_songs)
  end
end
