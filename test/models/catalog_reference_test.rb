# frozen_string_literal: true

require 'test_helper'

class CatalogReferenceTest < ActiveSupport::TestCase
  setup do
    @album = Album.create!(jan_code: 'catalog-jan')
    @track = Track.create!(album: @album, isrc: 'catalog-isrc')
    @original = Original.create!(code: 'work', title: '作品', short_title: '作', original_type: :other, series_order: 1)
    @song = OriginalSong.create!(original: @original, code: 'song', title: '原曲', track_number: 1)
    @link = TracksOriginalSong.create!(original_song: @song, track: @track)
  end

  test '参照キーは通常編集で変更できず、空欄や重複も保存しない' do
    assert_not @album.update(jan_code: 'other')
    assert_not @track.update(jan_code: Album.create!(jan_code: 'other').jan_code)
    assert_not @original.update(code: 'changed')
    assert_not @song.update(code: 'changed')
    assert_not Album.new(jan_code: ' ').valid?
    assert_not @album.reload.dup.valid?
    assert_not @track.reload.dup.valid?
    assert_not OriginalSong.find('song').update(title: ' ')
  end

  test '検証を通さない書き込みでも孤立した参照を拒否する' do
    [[@track, :jan_code], [@song, :original_code], [@link, :original_song_code]].each do |record, column|
      assert_raises(ActiveRecord::InvalidForeignKey) do
        ApplicationRecord.transaction(requires_new: true) do
          model = record.class
          connection = model.lease_connection
          connection.execute("UPDATE #{model.quoted_table_name} SET #{column} = 'orphan' WHERE #{model.primary_key} = #{connection.quote(record.id)}")
        end
      end
    end
  end

  test '原作品を削除すると楽曲とプレイリストを残して原曲の参照だけ外す' do
    playlist = SpotifyPlaylist.create!(name: '原曲', spotify_id: 'pl', spotify_user_id: 'owner', original_song: @song)
    @original.destroy!

    assert_nil playlist.reload.original_song_code
    assert_empty @track.reload.original_songs
  end
end
