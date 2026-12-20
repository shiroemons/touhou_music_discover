# frozen_string_literal: true

require 'csv'

# 公開側のキーと現在値を照合できるよう、差し替え前の URL も出力する。
class StreamingCorrections
  def self.write(jans, directory)
    albums = Album.unscoped.where(jan_code: jans).order(:jan_code)
    raise ArgumentError, '対象JANを確認してください' if jans.empty? || albums.size != jans.uniq.size

    links = []
    removals = []
    albums.each do |album|
      StreamingAlbumSelection::SERVICES.each_key do |key|
        service = key.to_sym
        current = album.public_send("#{service}_album")
        records = album.public_send("#{service}_albums")
        records.each do |edition|
          next if service == :spotify && !edition.active?

          if edition != current && edition.url.present?
            links << link(album, service, nil, edition.url, current&.url)
            removals << { service:, jan: album.jan_code, objectID: album.id, expected_url: edition.url } unless current
          end
          edition.public_send("#{service}_tracks").includes(:track).each do |row|
            next if current == edition && (service != :spotify || row.matching_album?(edition))

            replacement = row.track.public_send("#{service}_track", album)
            next if row.url.blank? || row.url == replacement&.url

            links << link(album, service, row.isrc, row.url, replacement&.url)
          end
        end
      end
    end
    directory.mkpath
    ExportFile.tsv(directory.join('link_changes.tsv')) do |file|
      file << %w[jan isrc service action expected_url replacement_url]
      links.sort_by { it.map(&:to_s) }.each { |link| file << link }
    end
    ExportFile.write(directory.join('algolia_removal_candidates.json')) { it.write(JSON.pretty_generate(removals)) }
  end

  def self.link(album, service, isrc, old_url, new_url)
    [album.jan_code, isrc, service == :ytmusic ? :youtube_music : service, new_url.present? ? 'replace' : 'unlink', old_url, new_url]
  end
  private_class_method :link
end
