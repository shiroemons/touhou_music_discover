# frozen_string_literal: true

# テストは開発環境と同じ Redis を使うため、出力の記録を分けないと、開発中の管理画面の「出力済み」が書き換わる。
Admin::AlgoliaExport.redis_key = "#{Admin::AlgoliaExport::REDIS_KEY}:test"

# 出力を記録するテストで include する。並列に動く別のテストの記録と混ざらないよう、テストごとに分ける。
module AdminAlgoliaExports
  extend ActiveSupport::Concern

  included do
    setup do
      @shared_algolia_export_key = Admin::AlgoliaExport.redis_key
      Admin::AlgoliaExport.redis_key = "#{@shared_algolia_export_key}:#{SecureRandom.uuid}"
    end

    teardown do
      RedisPool.get.del(Admin::AlgoliaExport.redis_key)
      Admin::AlgoliaExport.redis_key = @shared_algolia_export_key
    end
  end
end
