# frozen_string_literal: true

require 'test_helper'

class SpotifyParentRepairTest < ActiveSupport::TestCase
  include AdminCatalogFactory

  setup do
    @album = create_catalog_album('4582736136452', services: [:spotify])
    @source = @album.spotify_album
    @row = @source.spotify_tracks.sole
    @target = { 'id' => 'other', 'name' => '別版', 'album_type' => 'album', 'total_tracks' => 2,
                'external_ids' => { 'upc' => @album.jan_code }, 'label' => Album::TOUHOU_MUSIC_LABEL,
                'external_urls' => { 'spotify' => 'https://open.spotify.com/album/other' } }
    @items = [@row.spotify_id, 'missing'].map.with_index do |id, index|
      { 'id' => id, 'album' => { 'id' => 'other' }, 'disc_number' => 1, 'track_number' => index + 1,
        'external_ids' => { 'isrc' => index.zero? ? @row.isrc : 'other-isrc' } }
    end
    @row.update!(payload: @items.first)
    @repair = SpotifyParentRepair.new(@album, 'other')
  end

  test '全ページの照合後に親だけを変更し、再実行と切り戻しを保護する' do
    plan = with_catalog { @repair.preview }

    assert_equal 1, SpotifyAlbum.count
    assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!('invalid') }
    history = @repair.apply!(plan.fetch(:token))

    assert_equal 'other', @row.reload.spotify_album.spotify_id
    assert_not_predicate @row.spotify_album, :active?
    assert_equal @source, @album.reload.spotify_album
    assert_equal 1, SpotifyTrack.count
    assert_nil @repair.preview
    SpotifyParentRepair.undo!(history.reload)

    assert_equal @source, @row.reload.spotify_album
    assert_raises(StreamingAlbumSelection::Conflict) { SpotifyParentRepair.undo!(history) }
  end

  test 'UPC不一致・再リンク・ISRC不足・プレビュー後の変更では親を作らない' do
    with_catalog do
      @target['external_ids']['upc'] = 'wrong'
      assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
      @target['external_ids']['upc'] = @album.jan_code
      @items.last['linked_from'] = { 'id' => 'original' }
      assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
      @items.last.delete('linked_from')
      @items.last['external_ids'] = {}
      assert_raises(StreamingAlbumSelection::Conflict) { @repair.preview }
      @items.last['external_ids'] = { 'isrc' => 'other-isrc' }
      plan = @repair.preview
      @row.update!(name: '更新')
      assert_raises(StreamingAlbumSelection::Conflict) { @repair.apply!(plan.fetch(:token)) }
    end
    assert_equal 1, SpotifyAlbum.count
    assert_empty StreamingAlbumChange.all
  end

  private

  def with_catalog(&)
    target = @target
    items = @items
    albums = Class.new do
      define_singleton_method(:find) { |_id| SpotifyApi::Response.build(target) }
      define_singleton_method(:tracks) do |_id, offset:, **|
        SpotifyApi::Page.build('items' => [items.fetch(offset)], 'total' => items.size, 'offset' => offset, 'next' => offset.zero? ? 'next' : nil)
      end
    end
    tracks = Class.new do
      define_singleton_method(:find_many) { |_ids| SpotifyApi::Response.build(items) }
    end
    stub_const(SpotifyApi, :Album, albums) { stub_const(SpotifyApi, :Track, tracks, &) }
  end
end
