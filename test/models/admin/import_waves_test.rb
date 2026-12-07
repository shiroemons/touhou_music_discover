# frozen_string_literal: true

require 'test_helper'

module Admin
  class ImportWavesTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    setup do
      # 既存のデータより後の時刻に置き、最新の回だけを見る。
      @base = Time.utc(2100, 4, 1, 14, 30)
    end

    test 'keeps an import that crosses midnight or continues the next day in one wave' do
      register('9793000000010', @base)
      register('9793000000020', @base + 1.hour)
      register('9793000000030', @base + 24.hours)

      wave = ImportWaves.new.latest

      assert_equal 3, wave.albums_count
      assert_equal @base, wave.starts_at
      assert_equal @base + 24.hours, wave.ends_at
    end

    test 'starts a new wave after a gap longer than a day' do
      register('9793000000010', @base)
      register('9793000000020', @base + 24.hours + 1.second)

      latest, previous = ImportWaves.new.recent(2)

      assert_equal [1, 1], [latest.albums_count, previous.albums_count]
      assert_equal %w[2100-04-02 2100-04-01], [latest.key, previous.key]
    end

    test 'separates finished albums from those missing original songs' do
      finished = register('9793000000010', @base)
      finished.tracks.sole.original_songs << create_admin_original_song('WAVE-001')
      register('9793000000020', @base)

      wave = ImportWaves.new.latest

      assert_equal 1, wave.missing_albums_count
      assert_equal 1, wave.assigned_albums_count
    end

    test 'filters albums by the start date of a wave' do
      register('9793000000010', @base + 0.123456)
      register('9793000000020', @base + 2.days)
      waves = ImportWaves.new

      assert_equal %w[9793000000010], waves.filter(Album.all, '2100-04-01').pluck(:jan_code)
      assert_empty waves.filter(Album.all, 'unknown')
    end

    private

    def register(jan_code, created_at)
      create_catalog_album(jan_code, services: []).tap { |album| album.update!(created_at:) }
    end
  end
end
