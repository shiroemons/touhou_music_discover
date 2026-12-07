# frozen_string_literal: true

require 'test_helper'

module Admin
  class ResourceListTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    test 'keeps every record whichever column it is sorted by' do
      3.times { |index| create_catalog_album("979300000001#{index}", tracks: index + 1, circle: ('Sorted Circle' if index.odd?)) }
      Album.find_by!(jan_code: '9793000000012').circles << Circle.create!(name: 'Second Circle') << Circle.create!(name: 'Third Circle')
      create_admin_original_song('SORT-001')

      Resource.all.each do |resource|
        list = resource.list
        expected = resource.model_class.unscoped.pluck(resource.model_class.primary_key).sort

        [nil, *list.columns.select(&:sortable?).map(&:name)].product(%w[asc desc]).each do |name, direction|
          ids = list.sort(list.scope, name, direction).map(&:id).sort

          assert_equal expected, ids, "#{resource.key} #{name} #{direction}"
        end
      end
    end

    test 'puts records without a value last in both directions' do
      dated = create_catalog_album('9793000000020')
      dated.ytmusic_album.update!(distributed_on: Date.new(2026, 1, 1))
      newer = create_catalog_album('9793000000021')
      newer.ytmusic_album.update!(distributed_on: Date.new(2026, 2, 1))
      undated = create_catalog_album('9793000000022', services: %i[spotify])
      list = Resource.find!('albums').list

      assert_equal [dated, newer, undated], list.sort(list.scope, 'distributed_on', 'asc').to_a
      assert_equal [newer, dated, undated], list.sort(list.scope, 'distributed_on', 'desc').to_a
    end

    test 'lists circles with many albums first' do
      create_catalog_album('9793000000030', circle: 'Small Circle')
      %w[9793000000031 9793000000032].each { create_catalog_album(it, circle: 'Large Circle') }
      list = Resource.find!('circles').list

      assert_equal ['Large Circle', 'Small Circle'], list.sort(list.scope, nil, nil).map(&:name)
    end

    test 'keeps lists with few columns or with numbers right after the name from filling a wide screen' do
      narrow = Resource.all.select { it.list.narrow? }.map(&:key)

      assert_equal %w[circles master_artists original_songs originals spotify_playlists spotify_track_audio_features], narrow.sort
    end

    test 'does not load json columns' do
      create_catalog_album('9793000000040')
      record = Resource.find!('spotify_albums').list.scope.first

      assert_not record.has_attribute?(:payload)
      assert record.has_attribute?(:name)
    end

    test 'filters albums by missing service, import and circle' do
      complete = create_catalog_album('9793000000050', circle: 'Filter Circle')
      complete.update!(created_at: 10.days.ago)
      short = create_catalog_album('9793000000051', services: %i[spotify ytmusic line_music])
      wave_key = ImportWaves.new.latest.key

      assert_equal [short], filtered('albums', not_delivered: 'any')
      assert_equal [short], filtered('albums', not_delivered: 'apple_music')
      assert_empty filtered('albums', not_delivered: 'spotify')
      assert_equal [short], filtered('albums', wave: wave_key)
      assert_equal [complete], filtered('albums', circle: Circle.find_by!(name: 'Filter Circle').id)
    end

    test 'counts an inactive Spotify album as missing' do
      album = create_catalog_album('9793000000060')
      SpotifyAlbum.unscoped.find_by!(album:).update!(active: false)

      assert_equal [album], filtered('albums', not_delivered: 'spotify')
    end

    test 'finds missing albums even when an Apple Music album belongs to no album' do
      album = create_catalog_album('9793000000065', services: %i[spotify])
      create_catalog_album('9793000000066').apple_music_album.update!(album_id: nil)

      assert_includes filtered('albums', not_delivered: 'apple_music'), album
    end

    test 'filters LINE MUSIC albums by replacements that can be applied' do
      replaceable, taken = %w[9793000000070 9793000000071].map { create_catalog_album(it).line_music_album }
      create_replacement_candidate(replaceable, 'line-music-unused')
      create_replacement_candidate(taken, replaceable.line_music_id)

      assert_equal [replaceable], filtered('line_music_albums', replacement: 'available')
    end

    test 'ignores filter values it does not know' do
      album = create_catalog_album('9793000000080')

      assert_equal [album], filtered('albums', not_delivered: 'unknown', touhou: 'maybe')
      assert_empty filtered('albums', wave: 'not-a-date')
    end

    private

    def filtered(key, **values)
      resource = Resource.find!(key)
      active = resource.normalize_filters(values.stringify_keys)
      resource.list.sort(resource.filter(resource.list.scope, active), nil, nil).to_a
    end

    def create_replacement_candidate(line_music_album, candidate_id)
      LineMusicAlbumReplacementCandidate.create!(
        line_music_album:, line_music_id: candidate_id, name: 'Replacement'
      )
    end
  end
end
