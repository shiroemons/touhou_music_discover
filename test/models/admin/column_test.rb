# frozen_string_literal: true

require 'test_helper'

module Admin
  class ColumnTest < ActiveSupport::TestCase
    test 'aligns numbers to the end and leaves the rest at the start' do
      assert_equal :end, Column.new(name: :tracks_count, type: :number).align
      assert_equal :start, Column.new(name: :name, type: :title).align
    end

    test 'is sortable only when a sort is given' do
      assert_predicate Column.new(name: :name, sort: :name), :sortable?
      assert_not_predicate Column.new(name: :name), :sortable?
    end

    test 'rejects an unknown type or size' do
      assert_raises(ArgumentError) { Column.new(name: :name, type: :unknown) }
      assert_raises(ArgumentError) { Column.new(name: :name, size: :unknown) }
    end
  end
end
