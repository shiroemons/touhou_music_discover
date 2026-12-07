# frozen_string_literal: true

require 'test_helper'

class OriginalTest < ActiveSupport::TestCase
  include AdminCatalogFactory

  test 'locks the tracks of all its songs at once before it is destroyed' do
    songs = %w[DESTROY-011 DESTROY-012].map { create_admin_original_song(it, original_code: 'DESTROY') }
    tracks = create_catalog_album('9793000000091', tracks: 2).tracks.to_a
    tracks.zip(songs) { |track, song| track.original_songs << song }
    locks = []
    record_lock = ->(*, payload) { locks << payload if payload[:sql].include?('FOR UPDATE') }

    ActiveSupport::Notifications.subscribed(record_lock, 'sql.active_record') { songs.first.original.destroy! }

    assert_match(/ORDER BY "tracks"\."id" ASC FOR UPDATE\z/, locks.first[:sql])
    assert_equal 2, locks.first[:row_count]
    tracks.each { assert_empty it.reload.original_songs }
  end
end
