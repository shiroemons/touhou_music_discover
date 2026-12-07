# frozen_string_literal: true

# ホームの段を、カタログと実行記録の状態から組み立てる。
module AdminHomeScenarios
  extend ActiveSupport::Concern

  include AdminActionRuns
  include AdminAlgoliaExports
  include AdminCatalogFactory

  # 既定では、サークル・配信・配信日がそろい、原曲だけが付いていないアルバムになる。
  def register_album(jan_code, registered_at: 10.days.ago, circle: "Circle #{jan_code}", dated: true, **)
    album = travel_to(registered_at) { create_catalog_album(jan_code, circle:, **) }
    YtmusicAlbum.unscoped.where(album:).find_each { |record| record.update!(distribution_fetched_at: Time.current) } if dated
    album
  end

  def register_finished_album(jan_code, assigned_at: Time.current, registered_at: [10.days.ago, assigned_at].min, title: "Original Song #{jan_code}", **)
    register_album(jan_code, registered_at:, **).tap { |album| assign_original_songs(album, assigned_at:, title:) }
  end

  def assign_original_songs(album, assigned_at: Time.current, title: 'Original Song')
    original_song = create_admin_original_song("HOME-#{SecureRandom.hex(4)}", title:)
    album.tracks.reload.each { |track| TracksOriginalSong.create!(track:, original_song:, created_at: assigned_at) }
  end

  # 新譜の回とみなされる枚数を、同じ日に配信する。
  def register_release(date, jan_prefix)
    Admin::ReleaseForecast::MIN_ALBUMS.times do |index|
      create_catalog_album(format('%<prefix>s%<index>05d', prefix: jan_prefix, index:), services: %i[ytmusic]).ytmusic_album.update!(distributed_on: date)
    end
  end

  def start_action_run(resource_key, action_key, enqueued_at: Time.current)
    SecureRandom.uuid.tap do |run_id|
      travel_to(enqueued_at) do
        Admin::ActionRun.create!(
          run_id:, resource_key:, action_key:, action_label: action_key, redirect_path: '/admin',
          job_id: "job-#{run_id}", run_path: "/admin/#{resource_key}/actions/#{action_key}/runs/#{run_id}"
        )
        Admin::ActionRun.start!(run_id)
      end
    end
  end

  def while_running(*run_ids, &)
    states = run_ids.to_h { |run_id| ["job-#{run_id}", :claimed] }
    with_action_job_source(FakeActionJobSource.new(states), &)
  end

  # 自動の候補は、同じ名前・サークル・曲順で、原曲が付いているアルバムから探される。
  def register_auto_assignable_albums
    register_finished_album('9794000000010', name: 'Same Album', circle: 'Same Circle', assigned_at: 60.days.ago)
    register_album('9794000000020', name: 'Same Album', circle: 'Same Circle')
  end
end
