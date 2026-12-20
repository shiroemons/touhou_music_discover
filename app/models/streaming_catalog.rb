# frozen_string_literal: true

# 履歴を含む関連は削除や監査に残し、通常の参照だけを採用中の版に限定する。
module StreamingCatalog
  class << self
    def albums(service)
      case service
      when :spotify then SpotifyAlbum.unscoped.active
      when :apple_music then AppleMusicAlbum.unscoped.selected
      when :ytmusic then YtmusicAlbum.unscoped.selected
      when :line_music then LineMusicAlbum.unscoped
      else raise KeyError, "Unknown streaming service: #{service}"
      end
    end

    def tracks(service, album_ids: nil)
      matching = candidates(service).joins(:track)
      matching = matching.where(album_id: album_ids) if album_ids
      model = matching.klass
      # 同じ録音が採用版内に複数回現れる場合は、曲順を確認するまで全候補を保留する。
      unique_ids = matching.group(model.arel_table[:track_id]).having('COUNT(*) = 1')
                           .select(Arel.sql("(ARRAY_AGG(#{model.table_name}.id))[1]"))
      model.unscoped.where(id: unique_ids)
    end

    # 曲順の相関サブクエリでは外側の Track を参照するため、内部楽曲の JOIN は呼び出し側に任せる。
    def candidates(service)
      editions = albums(service)
      model = editions.klass.reflect_on_association(:"#{service}_tracks").klass
      table = model.arel_table
      matching = model.unscoped.joins(:album, :"#{service}_album")
                      .merge(editions)
                      .where(table[:album_id].eq(editions.klass.arel_table[:album_id]))
                      .where(Track.arel_table[:jan_code].eq(Album.arel_table[:jan_code]))
      service == :spotify ? matching.matching_album : matching
    end

    # 一括取得済みの関連を使う場合も、同じ内部楽曲に複数の候補が残れば保留する。
    def for_album(album, service)
      edition = album.public_send("#{service}_album")
      return [] unless edition

      for_edition(edition, service, album.public_send("#{service}_tracks"), album.jan_code)
    end

    def for_edition(edition, service, records, jan_code)
      matches = records.select do |record|
        record.track&.jan_code == jan_code && matches_edition?(record, edition, service)
      end
      matches.group_by(&:track_id).values.filter_map { |rows| rows.first if rows.one? }
    end

    def matches_edition?(record, edition, service)
      record.album_id == edition.album_id && record["#{service}_album_id"] == edition.id &&
        (service != :spotify || record.matching_album?(edition))
    end
  end
end
