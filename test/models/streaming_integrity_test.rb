# frozen_string_literal: true

require 'test_helper'

class StreamingIntegrityTest < ActiveSupport::TestCase
  setup do
    @album = Album.create!(jan_code: 'parent')
    @other = Album.create!(jan_code: 'other')
    @track = Track.create!(album: @album, isrc: 'song')
    @wrong = Track.create!(album: @other, isrc: 'song')
  end

  test '配信元によらず親の変更と別JANの楽曲を拒否する' do
    label = Album::TOUHOU_MUSIC_LABEL
    {
      spotify: [{ spotify_id: 'sp', album_type: 'album', label: }, { spotify_id: 'st', label: }],
      apple_music: [{ apple_music_id: 'am', label: }, { apple_music_id: 'at', label: }],
      line_music: [{ line_music_id: 'lm' }, { line_music_id: 'lt' }],
      ytmusic: [{ browse_id: 'yt' }, { video_id: 'v', playlist_id: 'pl' }]
    }.each do |service, (parent, child)|
      edition = StreamingCatalog.albums(service).klass.create!(**parent, name: '作品', album: @album)
      row = edition.public_send("#{service}_tracks").create!(**child, name: '曲', album: @album, track: @track)

      assert_not row.update(track: @wrong)
      assert_not row.reload.update(album: @other, track: @wrong)
      assert_not edition.update(album: @other)
      assert_equal @track, row.reload.track
      assert_equal @album, edition.reload.album
    end
  end

  test '画像表示や取得済み判定で読み取れない値は既存の配信情報に上書きしない' do
    label = Album::TOUHOU_MUSIC_LABEL
    {
      AppleMusicAlbum.create!(album: @album, name: '作品', apple_music_id: 'am', label:) => { attributes: { artwork: { url: 42 } } },
      YtmusicAlbum.create!(album: @album, name: '作品', browse_id: 'yt') => { thumbnails: [{ url: 42 }] },
      SpotifyAlbum.create!(album: @album, name: '作品', spotify_id: 'sp', album_type: 'album', label:) => { tracks: { items: [{ linked_from: [] }] } }
    }.each do |edition, payload|
      assert_not edition.update(payload:)
      assert_predicate edition.errors[:payload], :any?
    end
  end

  test '配信情報の構造が壊れていれば新しい内部アルバムも残さない' do
    data = Struct.new(:id, :upc, :name, :record_label, :url, :track_count, :release_date) do
      def as_json(*) = { 'attributes' => [] }
    end
    source = data.new('api', 'uncommitted', '作品', Album::TOUHOU_MUSIC_LABEL, 'url', 2, nil)

    assert_no_difference ['Album.count', 'AppleMusicAlbum.count'] do
      assert_raises(ActiveRecord::RecordInvalid) { AppleMusicAlbum.save_album(source) }
    end
  end
end
