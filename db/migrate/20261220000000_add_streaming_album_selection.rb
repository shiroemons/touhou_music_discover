# frozen_string_literal: true

class AddStreamingAlbumSelection < ActiveRecord::Migration[8.1]
  TABLES = %i[apple_music_albums ytmusic_albums].freeze

  def up
    TABLES.each do |table|
      add_column table, :selection_status, :string, null: false, default: 'candidate'
      add_column table, :selection_reason, :text
      add_column table, :reviewed_at, :datetime
      add_check_constraint table, "selection_status IN ('selected', 'candidate', 'rejected')", name: "#{table}_selection_status"

      # 既に複数版がある場合は登録順で決めず、監査後に明示的に採用する。
      execute <<~SQL.squish
        UPDATE #{table} SET selection_status = 'selected'
        WHERE album_id IN (SELECT album_id FROM #{table} GROUP BY album_id HAVING count(*) = 1)
      SQL
      add_index table, :album_id, unique: true, where: "selection_status = 'selected'", name: "#{table}_selected_album"
    end

    add_index :spotify_albums, :spotify_id, unique: true, name: 'unique_spotify_album_external_id'
    remove_index :spotify_albums, name: 'index_spotify_albums_on_spotify_id'

    create_table :streaming_album_changes, id: :uuid do |t|
      t.references :album, type: :uuid, null: false, foreign_key: true
      t.string :service, null: false
      t.text :reason, null: false
      t.jsonb :before_snapshot, null: false
      t.jsonb :after_snapshot, null: false
      t.string :action_run_id
      t.timestamps
    end
  end

  def down
    drop_table :streaming_album_changes
    add_index :spotify_albums, :spotify_id
    remove_index :spotify_albums, name: 'unique_spotify_album_external_id'
    TABLES.each do |table|
      remove_index table, name: "#{table}_selected_album"
      remove_check_constraint table, name: "#{table}_selection_status"
      remove_column table, :reviewed_at
      remove_column table, :selection_reason
      remove_column table, :selection_status
    end
  end
end
