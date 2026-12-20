# frozen_string_literal: true

require 'test_helper'

module Admin
  class BulkRetrievalTrackerTest < ActiveSupport::TestCase
    include AdminActionRuns

    setup do
      @id = SecureRandom.uuid
      ActionRun.create!(run_id: @id, resource_key: 'albums', action_key: 'bulk_retrieval', action_label: '一括取得', redirect_path: '/admin')
      @progress = ActionProgress.new(@id)
    end

    test '実行中に確定した新規行だけを集計し、工程をまたいで保持する' do
      ActionProgress.with(@progress) do
        @progress.start_bulk
        album = Album.create!(jan_code: '9876543210011')

        assert_equal({ 'albums' => 1 }, snapshot['additions'])

        album.update!(is_touhou: false)
        Album.transaction(requires_new: true) do
          Album.create!(jan_code: '9876543210022')
          raise ActiveRecord::Rollback
        end
        ActionProgress.with(nil) { Album.create!(jan_code: '9876543210033') }
        Track.create!(album:, isrc: 'JPABC2612345')
        @progress.advance(message: 'Apple Music')
      end

      assert_equal({ 'albums' => 1, 'tracks' => 1 }, snapshot['additions'])
      assert_equal 2, snapshot['boundaries'].size
      assert_nil BulkRetrievalTracker.current
    end

    test '再試行までの待機は進捗と別に記録し、再開後に待機を解除する' do
      @progress.start_bulk
      @progress.bulk.retry_in(30, '接続エラー')

      assert_in_delta 30.seconds.from_now.to_f, snapshot['retry_at'], 1

      @progress.update_step(current: 1, total: 27, message: '再開')

      assert_nil snapshot['retry_at']
      assert_equal 1, snapshot['retries']
    end

    private

    def snapshot
      ActionRun.find!(@id).fetch('bulk')
    end
  end
end
