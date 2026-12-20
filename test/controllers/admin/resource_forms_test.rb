# frozen_string_literal: true

require 'test_helper'

module Admin
  class ResourceFormsTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'explains which field breaks a database constraint' do
      Circle.create!(name: 'Taken Circle')
      create_admin_original_song('FORM-001', original_code: 'FORM')
      song = { code: 'FORM-002', original_code: 'FORM', title: 'Form Song', track_number: 2 }
      original = { code: 'FORM', title: 'Form Original', short_title: 'Form', original_type: 'windows', series_order: 1 }

      {
        ['circles', :name, { name: 'Taken Circle' }] => '名前はすでに存在します',
        ['originals', :code, original] => 'コードはすでに存在します',
        ['original_songs', :code, song.merge(code: 'FORM-001')] => 'コードはすでに存在します',
        ['original_songs', :track_number, song.merge(track_number: '')] => 'トラック番号を入力してください',
        ['original_songs', :original_code, song.merge(original_code: '')] => '原作コードを入力してください',
        ['original_songs', :original_code, song.merge(original_code: 'UNKNOWN')] => '原作コードに当てはまるデータがありません'
      }.each do |(key, attribute, record), message|
        post admin_resources_url(key), params: { record: }

        assert_response :unprocessable_content
        assert_select '#admin-form-error-summary li', text: message
        assert_select "#admin-form-error-summary + form [name='record[#{attribute}]'][aria-invalid=true]"
        assert_select "##{key}_#{attribute}_error li", text: message
      end
    end

    test 'explains a constraint when an existing record is edited' do
      Circle.create!(name: 'Taken Circle')
      circle = Circle.create!(name: 'Edited Circle')

      patch admin_resource_url('circles', circle), params: { record: { name: 'Taken Circle' } }

      assert_response :unprocessable_content
      assert_select '#admin-form-error-summary li', text: '名前はすでに存在します'
      assert_equal 'Edited Circle', circle.reload.name
    end

    test 'keeps the code that other records refer to when an original or a song is edited' do
      edited, other = %w[FORM-011 FORM-012].map { create_admin_original_song(it, title: "Song #{it}", original_code: "O-#{it}") }

      { 'original_songs' => [edited, other], 'originals' => [edited.original, other.original] }.each do |key, (record, another)|
        get admin_edit_resource_url(key, record)

        assert_select "input##{key}_code[readonly]"

        patch admin_resource_url(key, record), params: { record: { code: another.code, title: 'Edited Title' } }

        assert_redirected_to admin_resource_url(key, record)
        assert_equal 'Edited Title', record.reload.title
        assert_not_equal 'Edited Title', another.reload.title
      end
    end

    test 'keeps the tracks of an album when the album is edited' do
      album = create_catalog_album('9794000000010', tracks: 2)

      get admin_edit_resource_url('albums', album)

      assert_select 'input#albums_jan_code[readonly]'

      patch admin_resource_url('albums', album), params: { record: { jan_code: '9794000000019', is_touhou: '0' } }

      assert_redirected_to admin_resource_url('albums', album)
      assert_not album.reload.is_touhou
      assert_equal 2, album.tracks.count
    end

    test 'tells what else disappears before a record is deleted' do
      album = create_catalog_album('9794000000020', tracks: 2, circle: 'Deleted Circle', name: 'Deleted Album')
      song = create_admin_original_song('FORM-021', original_code: 'DELETED')
      assigned, unassigned = album.tracks.to_a
      assigned.original_songs << song

      {
        album => '中の2曲と、その配信データや原曲の設定も消えます。',
        assigned => '各サービスの配信データ4件と、付けた原曲の設定1件も消えます。',
        unassigned => '各サービスの配信データ4件も消えます。',
        album.spotify_album => 'このサービスの曲のデータ2件も消えます。',
        album.circles.sole => '1枚のアルバムからこのサークルが外れます。',
        song => '1曲からこの原曲が外れます。',
        song.original => '中の原曲1曲と、曲に付けた原曲の設定1件も消えます。',
        Circle.create!(name: 'Unused Circle') => ''
      }.each do |record, impact|
        get admin_edit_resource_url(record.model_name.plural, record)

        assert_select '.adm-danger-zone p', text: "#{impact.sub(/\A(?=.)/, '削除すると、')}この操作は元に戻せません。"
        assert_includes css_select('.adm-danger-zone form').first['data-turbo-confirm'], "」を削除します。#{impact}削除後は"
      end
      get admin_edit_resource_url('albums', album)

      assert_match(/\Aアルバム「Deleted Album」を/, css_select('.adm-danger-zone form').first['data-turbo-confirm'])
    end

    test 'keeps everything when an album with a replacement history cannot be deleted' do
      album = create_catalog_album('9794000000030', tracks: 2)
      LineMusicAlbumReplacementHistory.create!(
        line_music_album: album.line_music_album, old_line_music_id: 'old', new_line_music_id: 'new', new_url: 'https://example.com/new', new_total_tracks: 2
      )

      assert_no_difference(['Album.count', 'Track.count', 'SpotifyTrack.count']) { delete admin_resource_url('albums', album) }

      assert_redirected_to admin_resource_url('albums', album)
      assert_equal '差し替えの履歴など、残しておくデータがあるため削除できません。', flash[:alert]
    end

    test 'tells where to look when an album has two albums on one service' do
      album = create_catalog_album('9794000000040')
      create_service_album(:apple_music, album, album.tracks, name: '別版', apple_music_id: 'other')

      assert_no_difference(['Album.count', 'Track.count', 'AppleMusicAlbum.count']) { delete admin_resource_url('albums', album) }

      assert_redirected_to admin_resource_url('albums', album)
      assert_match(/配信版と判断履歴/, flash[:alert])
    end

    test 'offers only the values that can be saved' do
      get admin_new_resource_url('originals')

      assert_equal(Original.original_types.keys, css_select('select#originals_original_type option').pluck('value').compact_blank)
      assert_select 'select#originals_original_type option[value=pc98]', text: Original::TYPE_LABELS[:pc98]

      get admin_new_resource_url('master_artists')

      assert_select 'select#master_artists_streaming_type option[value=spotify]', text: 'Spotify'
      assert_select 'form.adm-form [required]', count: 3

      artist = MasterArtist.create!(name: 'Form Artist', key: 'form', streaming_type: 'spotify')
      get admin_edit_resource_url('master_artists', artist)

      assert_select 'select#master_artists_streaming_type[required]'
      assert_select 'select#master_artists_streaming_type option[selected][value=spotify]'
    end

    test 'stops an empty name before it is sent unless it has already been saved empty' do
      get admin_new_resource_url('original_songs')

      assert_equal(%w[code original_code title track_number], css_select('form.adm-form [required]').map { it['name'][/\[(.+)\]/, 1] })

      get admin_edit_resource_url('circles', Circle.create!(name: 'Edited Circle'))

      assert_select 'input#circles_name[required]'

      legacy = Circle.new(name: '')

      assert_not legacy.valid?
      legacy.save!(validate: false)
      get admin_edit_resource_url('circles', legacy)

      assert_select 'form.adm-form [required]', count: 0
    end

    test 'has a message for every validation in each language' do
      errors = { PresenceValidator: :blank, UniquenessValidator: :taken, InclusionValidator: :inclusion }
      used = Resource.all.flat_map { it.model_class.validators.map { |validator| validator.class.name.demodulize.to_sym } }.uniq

      assert_empty used - errors.keys
      I18n.available_locales.intersection(%i[ja en]).product([*errors.values, :required]).each do |locale, message|
        assert I18n.exists?("errors.messages.#{message}", locale) || I18n.exists?("activerecord.errors.messages.#{message}", locale), "#{locale} #{message}"
      end
    end
  end
end
