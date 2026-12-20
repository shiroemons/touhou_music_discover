# frozen_string_literal: true

class ProtectCatalogReferences < ActiveRecord::Migration[8.1]
  def change
    add_foreign_key :tracks, :albums, column: :jan_code, primary_key: :jan_code
    add_foreign_key :original_songs, :originals, column: :original_code, primary_key: :code
    add_foreign_key :tracks_original_songs, :original_songs, column: :original_song_code, primary_key: :code
    add_foreign_key :spotify_playlists, :original_songs, column: :original_song_code, primary_key: :code, on_delete: :nullify
  end
end
