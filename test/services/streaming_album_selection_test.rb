# frozen_string_literal: true

require 'test_helper'

class StreamingAlbumSelectionTest < ActiveSupport::TestCase
  setup do
    @album = Album.create!(jan_code: 'selection-test')
    @old = YtmusicAlbum.create!(album: @album, name: '旧版', browse_id: 'old')
    @new = YtmusicAlbum.create!(album: @album, name: '新版', browse_id: 'new')
    @selection = StreamingAlbumSelection.new(@album, :ytmusic)
    @changes = { old: 'rejected', new: 'selected' }
  end

  test '採用の切り替えを記録し、同じ選択で再実行しても二重登録しない' do
    assert_equal @old, @album.reload.ytmusic_album
    before = @selection.snapshot
    change = @selection.apply!(statuses: @changes, reason: '別作品を除外', expected: before)

    assert_equal @new, @album.ytmusic_album
    assert_predicate @old.reload, :rejected?
    assert_equal 2, @album.ytmusic_albums.size
    assert_equal before, change.reload.before_snapshot
    assert_nil @selection.apply!(statuses: @changes, reason: '再実行', expected: change.after_snapshot)
    assert_equal 1, StreamingAlbumChange.count
  end

  test '確認後の変更と二重採用を拒否する' do
    before = @selection.snapshot
    @new.update!(name: '別の名称')

    assert_raises(StreamingAlbumSelection::Conflict) { @selection.apply!(statuses: @changes, reason: '確認', expected: before) }
    assert_raises(StreamingAlbumSelection::Conflict) { @selection.apply!(statuses: { new: 'selected' }, reason: '確認', expected: @selection.snapshot) }
    assert_empty StreamingAlbumChange.all
    assert_equal @old, @album.reload.ytmusic_album
  end

  test '履歴の保存に失敗したら採用状態も戻す' do
    before = @selection.snapshot
    invalid_history = Class.new do
      def self.create!(**)
        raise ActiveRecord::RecordInvalid
      end
    end

    stub_const(Object, :StreamingAlbumChange, invalid_history) do
      assert_raises(ActiveRecord::RecordInvalid) do
        @selection.apply!(statuses: @changes, reason: '照合', expected: before)
      end
    end
    assert_equal before, @selection.snapshot
  end
end
