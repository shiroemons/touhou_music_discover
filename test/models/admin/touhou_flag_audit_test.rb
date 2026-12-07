# frozen_string_literal: true

require 'test_helper'

module Admin
  class TouhouFlagAuditTest < ActiveSupport::TestCase
    include AdminHomeScenarios

    test 'counts nothing while the flags match the original songs' do
      register_finished_album('9796000000010')
      register_album('9796000000020').update!(is_touhou: false)

      assert_equal 0, TouhouFlagAudit.new.count
    end

    test 'counts every track and album that the action fixes' do
      register_finished_album('9796000000010').update!(is_touhou: false)
      register_finished_album('9796000000020', title: 'オリジナル')
      register_finished_album('9796000000030', title: 'その他', tracks: 2)
      mixed = register_album('9796000000040', tracks: 2)
      mixed.tracks.first.original_songs << create_admin_original_song('AUDIT-OTHER', title: 'その他')
      mixed.tracks.first.original_songs << create_admin_original_song('AUDIT-SONG')
      flags = -> { [Track, Album].flat_map { |model| model.unscoped.order(:id).pluck(:id, :is_touhou) }.to_h }
      before = flags.call

      count = TouhouFlagAudit.new.count
      Actions::ChangeTouhouFlag.new.handle({})

      assert_equal 6, count
      assert_equal(count, flags.call.count { |id, is_touhou| before.fetch(id) != is_touhou })
      assert_equal 0, TouhouFlagAudit.new.count
    end
  end
end
