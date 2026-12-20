# frozen_string_literal: true

require 'test_helper'

class StreamingAlbumConcurrencyTest < ActiveSupport::TestCase
  # 別々の接続から同じ親が見える必要がある。
  self.use_transactional_tests = false

  test '同じJANに並行して版を追加しても採用は1件に限る' do
    album = Album.create!(jan_code: SecureRandom.uuid)
    start = Queue.new
    workers = %w[first second].map do |id|
      Thread.new do
        Album.connection_pool.with_connection do
          start.pop
          YtmusicAlbum.create!(album_id: album.id, name: id, browse_id: id)
        end
      end
    end
    workers.size.times { start << true }
    workers.each(&:value)

    assert_equal %w[candidate selected], album.ytmusic_albums.pluck(:selection_status).sort
  ensure
    album&.destroy!
  end
end
