# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  # 1 枚ずつの画面に続きの入力欄が出るかどうかは、CSS の表示条件と Turbo の遅延読み込みで決まる。
  class OriginalSongAssignmentsTest < ApplicationSystemTestCase
    include AdminCatalogFactory

    setup do
      @song = create_admin_original_song('SYSTEM-ASSIGNMENT', title: 'System Assignment Song')
      @album, @next_album, = %w[9777777770913 9777777770912 9777777770911].map { create_catalog_album(it, tracks: 2) }
    end

    test 'saves the following albums together on a tall screen and shows them saved after going back' do
      open_album(height: 1800)

      assert_selector '.adm-asg-following .adm-asg-table'
      assign(@next_album.tracks.first)
      find('.adm-asg-acts .adm-btn--primary', exact_text: '3枚を保存して次へ').click

      assert_no_current_path album_path
      assert_equal [@song], @next_album.tracks.first.original_songs.to_a

      go_back

      assert_current_path album_path
      assert_selector "#{row(@next_album.tracks.first)} input[name$='[loaded_codes]'][value='#{@song.code}']", visible: :hidden
    end

    test 'neither loads nor sends the following albums on a low screen' do
      open_album(height: 1100)

      assert_no_selector '.adm-asg-following .adm-asg-table', visible: :all
      assign(@album.tracks.first)
      find('.adm-asg-acts .adm-btn--primary', exact_text: '保存して次へ').click

      assert_current_path admin_track_original_song_assignments_path(album: @next_album.jan_code)
      assert_equal [@song], @album.tracks.first.original_songs.to_a
    end

    private

    def album_path = admin_track_original_song_assignments_path(album: @album.jan_code)

    def open_album(height:)
      page.current_window.resize_to(3008, height)
      visit album_path
    end

    def row(track) = "tr:has(input[name='assignments[#{track.id}][original_song_codes]'])"

    def assign(track)
      within(row(track)) do
        find('input[role=combobox]').set(@song.title)
        find('[role=option]', text: @song.title).click

        assert_selector "input[name$='[original_song_codes]'][value='#{@song.code}']", visible: :hidden
      end
    end
  end
end
