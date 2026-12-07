# frozen_string_literal: true

require 'test_helper'

module Admin
  class OriginalUsageTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    test 'counts a track once per work and once for each of its original songs' do
      first, second = create_songs('W-1', 'W-1-1', 'W-1-2')
      elsewhere, = create_songs('W-2', 'W-2-1')
      both, across = create_tracks(2)
      both.original_songs << [first, second]
      across.original_songs << [first, elsewhere]

      works = works_by_code

      assert_equal({ 'W-1' => 2, 'W-2' => 1 }, works.transform_values { it.tracks.count })
      assert_equal({ 'W-1-1' => 2, 'W-1-2' => 1 }, works['W-1'].songs.to_h { [it.record.code, it.tracks.count] })
      assert_equal 2, OriginalUsage.new.largest_work
      assert_equal 2, OriginalUsage.new.largest_song
    end

    test 'orders types as defined and works by tracks, then by code' do
      create_songs('W-1', 'W-1-1')
      create_songs('W-2', 'W-2-1')
      create_songs('W-3', 'W-3-1').first.tracks << create_tracks(1)
      create_songs('P-1', 'P-1-1', type: 'pc98').first.tracks << create_tracks(2)
      create_songs('U-1', 'U-1-1')
      # 検証を通らない一括投入と同じ状態にする
      Original.lease_connection.execute("UPDATE originals SET original_type = 'unknown' WHERE code = 'U-1'")

      groups = OriginalUsage.new.groups

      assert_equal ['windows', 'pc98', nil], groups.map(&:type)
      assert_equal([%w[W-3 W-1 W-2], %w[P-1], %w[U-1]], groups.map { |group| group.works.map { it.record.code } })
    end

    test 'keeps works and songs in their original order when asked' do
      _first, second, = create_songs('W-1', 'W-1-3', 'W-1-1', 'W-1-2')
      create_songs('W-2', 'W-2-1').first.tracks << create_tracks(3)
      create_songs('P-1', 'P-1-1', type: 'pc98')
      second.tracks << create_tracks(1)

      usage = OriginalUsage.new(order: :original)
      works = usage.groups.map(&:works)

      assert_equal([%w[W-1 W-2], %w[P-1]], works.map { |members| members.map { it.record.code } })
      # コードと曲番が食い違うときは、曲番を優先する
      assert_equal(%w[W-1-3 W-1-1 W-1-2], usage.arrange(works.first.first.songs).map { it.record.code })
      assert_equal(%w[W-2-1 W-1-1], usage.top_songs.map { it.record.code })
    end

    test 'names works by their full title only where the short title is shared' do
      { 'W-1' => ['Series Vol.1', 'Series'], 'W-2' => ['Series Vol.2', 'Series'], 'W-3' => ['Single Work', 'Single'], 'W-4' => ['Untitled Work', ''] }
        .each { |code, (title, short_title)| create_songs(code, "#{code}-1").first.original.update!(title:, short_title:) }
      create_songs('P-1', 'P-1-1', type: 'pc98').first.original.update!(title: 'Single Remake', short_title: 'Single')

      names = OriginalUsage.new.groups.flat_map { |group| group.works.map { group.name(it) } }

      assert_equal ['Series Vol.1', 'Series Vol.2', 'Single', 'Untitled Work', 'Single'], names
    end

    test 'leaves out duplicated songs only while no track uses them' do
      _single, used, _unused = create_songs('W-1', 'W-1-1', 'W-1-2', 'W-1-3')
      OriginalSong.where(code: %w[W-1-2 W-1-3]).update!(is_duplicate: true)
      create_songs('W-2', 'W-2-1').first.update!(is_duplicate: true)
      Original.create!(code: 'W-3', title: 'Empty', short_title: 'Empty', original_type: 'windows', series_order: 1)
      used.tracks << create_tracks(1)

      works = works_by_code

      assert_equal(%w[W-1-1 W-1-2], works['W-1'].songs.map { it.record.code })
      assert_equal(%w[W-1-2 W-1-1], OriginalUsage.new.arrange(works['W-1'].songs).map { it.record.code })
      assert_equal({ 'W-1' => 1, 'W-2' => 1, 'W-3' => 0 }, works.transform_values(&:omitted_count))
      assert_equal({ 'W-1' => false, 'W-2' => true, 'W-3' => false }, works.transform_values(&:duplicates_only?))
    end

    test 'keeps items that are not a specific song apart from the ranking' do
      original, other, unused = create_songs('W-9', 'W-9-1', 'W-9-2', 'W-9-3')
      original.update!(title: 'オリジナル')
      other.update!(title: 'その他')
      unused.update!(title: '原曲多数')
      original.tracks << create_tracks(1)
      other.tracks << create_tracks(3)

      usage = OriginalUsage.new

      assert_empty usage.groups
      assert_empty usage.top_songs
      assert_empty usage
      assert_equal(%w[その他 オリジナル], usage.unspecified_songs.map { it.record.title })
    end

    test 'splits every track into exactly one of the totals' do
      arrangement, original, mixed, _unassigned, dangling = create_tracks(5)
      song, = create_songs('W-1', 'W-1-1')
      other = create_songs('W-9', 'W-9-1').first.tap { it.update!(title: 'オリジナル') }
      arrangement.original_songs << song
      original.original_songs << other
      mixed.original_songs << [song, other]
      dangling.original_songs << create_songs('W-2', 'W-2-1')
      # 原曲だけが消えて、紐づけが残った状態にする
      OriginalSong.where(code: 'W-2-1').delete_all

      totals = OriginalUsage.new.totals

      assert_equal({ arrangements: 1, original_or_other: 2, unassigned: 2 }, totals.to_h { [it.key, it.count] })
      assert_equal Track.count, totals.sum(&:count)
    end

    test 'grades songs by the number of tracks' do
      counts = [0, 1, 9, 10, 49, 50, 199, 200, 499, 500, 963]
      levels = counts.map { |count| OriginalUsage::Song.new(record: nil, original: nil, tracks: ListCount.new(key: 'song', count:, href: '')).level }

      assert_equal [0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5], levels
    end

    private

    def works_by_code = OriginalUsage.new.groups.flat_map(&:works).index_by { it.record.code }.sort.to_h

    def create_songs(original_code, *codes, type: 'windows')
      songs = codes.each_with_index.map do |code, index|
        create_admin_original_song(code, original_code:).tap { it.update!(track_number: index + 1) }
      end
      songs.first.original.update!(original_type: type)
      songs
    end

    def create_tracks(number)
      @jan_code = (@jan_code || '9795000000000').succ
      create_catalog_album(@jan_code, tracks: number, services: []).tracks.order(:isrc).to_a
    end
  end
end
