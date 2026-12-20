# frozen_string_literal: true

require 'digest'

namespace :streaming do
  desc '指定JANの公開先で照合するURL差分とAlgoliaの削除候補をローカルに出力する'
  task corrections: :environment do
    StreamingCorrections.write(ENV.fetch('JAN_CODES').split(',').map(&:strip), MusicExport::DIRECTORY.join('corrections'))
  end

  desc 'アルバム・通常版・スリム版をまとめて照合し、整合した場合だけ出力する'
  task export: :environment do
    MusicExport.bundle do |name, staging|
      task = Rake::Task["touhou_music_discover:export:#{name}"]
      task.reenable
      task.invoke(staging)
    end
  end

  desc 'SpotifyのアルバムIDとUPC・レーベル・日本向け配信状態を読み取り専用で照会する'
  task spotify_metadata: :environment do
    if (limit = SpotifyRateLimit.current)
      abort "Spotifyのレート制限中です。解除予定 #{limit.expires_at_jst}"
    end
    ENV.fetch('SPOTIFY_IDS').split(',').each do |id|
      abort 'アルバムIDが不正です' unless id.match?(/\A[a-zA-Z0-9]{22}\z/)
      album = SpotifyApi::Album.find(id)
      japan = SpotifyApi::Album.find(id, market: 'JP')
      puts JSON.generate(id: album.id, name: album.name, upc: album.dig('external_ids', 'upc'), label: album.label,
                         total: album.total_tracks, jp_id: japan.id, playable: japan.is_playable, restrictions: japan.restrictions)
    end
  rescue *SpotifyRetry::RATE_LIMIT_ERRORS => e
    SpotifyRateLimit.record_from_error!(e, source: 'streaming:spotify_metadata')
    raise
  end

  desc '同一JANの複数版、共有されたYouTube Musicアルバム、Spotifyの親不一致を監査する'
  task audit: :environment do
    puts JSON.pretty_generate(StreamingAudit.call)
  end

  desc 'Spotifyの混入曲を全ページ照合し、確認済みの別版にだけ移す'
  task repair_spotify_parent: :environment do
    id = ENV.fetch('SPOTIFY_ID')
    abort 'アルバムIDが不正です' unless id.match?(/\A[a-zA-Z0-9]{22}\z/)
    repair = SpotifyParentRepair.new(Album.find_by!(jan_code: ENV.fetch('JAN')), id)
    plan = repair.preview
    puts plan ? JSON.pretty_generate(plan) : '変更なし'
    next unless plan && ENV['APPLY'] == '1'

    puts "変更履歴 #{repair.apply!(ENV.fetch('CONFIRM')).id}"
  end

  desc '配信版を確認し、確認時の識別子を指定した場合だけ採用状態を変更する'
  task select: :environment do
    album = Album.find_by!(jan_code: ENV.fetch('JAN'))
    service = ENV.fetch('SERVICE')
    selection = StreamingAlbumSelection.new(album, service)
    before = selection.snapshot
    statuses = JSON.parse(ENV.fetch('STATUSES', '{}'))
    reason = ENV.fetch('REASON', '')
    token = Digest::SHA256.hexdigest(JSON.generate([album.id, service, before, statuses, reason]))
    puts JSON.pretty_generate(jan: album.jan_code, service:, before:, statuses:, reason:, token:)
    next unless ENV['APPLY'] == '1'

    abort 'プレビューと適用内容が一致しません' unless ENV['CONFIRM'] == token
    history = selection.apply!(statuses:, reason:, expected: before)
    puts history ? "変更履歴 #{history.id}" : '変更なし'
  end

  desc '採用状態の変更を履歴から戻す。適用後に変更された版は対象外'
  task undo_selection: :environment do
    history = StreamingAlbumChange.find(ENV.fetch('CHANGE_ID'))
    if history.service == 'spotify_parent'
      puts "取り消し対象 #{history.reason}"
      SpotifyParentRepair.undo!(history) if ENV['APPLY'] == '1'
      next
    end
    selection = StreamingAlbumSelection.new(history.album, history.service)
    statuses = history.before_snapshot.transform_values { |row| row.fetch('status') }
    puts JSON.pretty_generate(jan: history.album.jan_code, service: history.service, statuses:)
    next unless ENV['APPLY'] == '1'

    selection.apply!(statuses:, reason: "変更履歴 #{history.id} を取り消し", expected: history.after_snapshot)
  end
end
