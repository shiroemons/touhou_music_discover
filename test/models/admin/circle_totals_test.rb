# frozen_string_literal: true

require 'test_helper'

module Admin
  class CircleTotalsTest < ActiveSupport::TestCase
    include AdminCatalogFactory

    test 'counts an album by several circles for each of them' do
      create_catalog_album('9795200000001', tracks: 3, circle: 'Alpha').circles << Circle.create!(name: 'Beta')
      create_catalog_album('9795200000002', tracks: 1, circle: 'Alpha')

      entries = CircleTotals.new.groups.flat_map(&:entries)

      assert_equal([['Alpha', 2, 4], ['Beta', 1, 3]], entries.map { [it.record.name, it.albums.count, it.tracks.count] })
      assert_equal 2, CircleTotals.new.largest(:albums)
      assert_equal 4, CircleTotals.new.largest(:tracks)
    end

    test 'ranks by the chosen count, gives ties the same rank and breaks them by the other count, then by name' do
      { 'Alpha' => [1, 1], 'Beta' => [4], 'Gamma' => [4], 'Delta' => [5] }.each_with_index do |(circle, albums), index|
        albums.each_with_index { |tracks, number| create_catalog_album("979520000#{index}#{number}00", tracks:, circle:) }
      end

      assert_equal [['Alpha', 1], ['Delta', 2], ['Beta', 2], ['Gamma', 2]], ranks(CircleTotals.new)
      assert_equal [['Delta', 1], ['Beta', 2], ['Gamma', 2], ['Alpha', 4]], ranks(CircleTotals.new(order: :tracks))
    end

    test 'divides circles at the boundaries and skips empty groups' do
      circles = { 'Alpha' => 50, 'Beta' => 49, 'Gamma' => 20, 'Delta' => 1 }
      circles.each { |name, albums| create_albums(name, albums) }

      groups = CircleTotals.new.groups

      assert_equal([[50, nil, %w[Alpha]], [20, 49, %w[Beta Gamma]], [1, 1, %w[Delta]]], groups.map { [it.from, it.upto, it.entries.map { |entry| entry.record.name }] })
    end

    test 'keeps circles whose albums have no tracks and sets aside circles without albums' do
      create_albums('Alpha', 1)
      Circle.create!(name: 'Empty')

      totals = CircleTotals.new(order: :tracks)

      assert_equal([[0, 0, %w[Alpha]]], totals.groups.map { [it.from, it.upto, it.entries.map { |entry| entry.record.name }] })
      assert_equal %w[Empty], totals.without_albums.map(&:name)
      assert_not_predicate totals, :empty?
    end

    private

    def ranks(totals) = totals.groups.flat_map(&:entries).map { [it.record.name, totals.rank(it)] }

    def create_albums(name, count)
      circle = Circle.create!(name:)
      count.times { |index| circle.albums << Album.create!(jan_code: "#{name}-#{index}") }
    end
  end
end
