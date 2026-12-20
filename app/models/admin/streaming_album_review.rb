# frozen_string_literal: true

module Admin
  class StreamingAlbumReview
    attr_reader :before, :statuses, :reason, :jan_code

    def self.status(record)
      return record.selection_status unless record.is_a?(SpotifyAlbum)

      record.active? ? 'selected' : 'candidate'
    end

    def self.options(record)
      values = record.is_a?(SpotifyAlbum) ? %w[selected] : %w[selected candidate rejected]
      values - [status(record)]
    end

    def initialize(record, fields)
      fields = fields.with_indifferent_access
      @reason = fields[:reason].to_s.strip
      @jan_code = record.jan_code
      @record_id = record.id
      @service = StreamingService.for_model(record.class).key
      @selection = StreamingAlbumSelection.new(record.album, @service)
      @before = @selection.snapshot
      target = before.find { |_id, row| row.fetch('id') == record.id }&.first
      @statuses = {}
      return unless target && self.class.options(record).include?(fields[:status])

      if fields[:status] == 'selected'
        before.each { |id, row| @statuses[id] = 'candidate' if row.fetch('status') == 'selected' }
      end
      @statuses[target] = fields[:status]
    end

    def ready?
      statuses.any? && reason.present?
    end

    # 確認画面とジョブの間に、入力や採用先以外の候補・子の変更もあれば再確認を求める。
    def fingerprint
      Digest::SHA256.hexdigest(JSON.generate([jan_code, @record_id, @service, before, statuses, reason]))
    end

    def apply!(expected:, action_run_id:)
      raise StreamingAlbumSelection::Conflict, I18n.t('admin.actions.review_streaming_album.no_targets') unless ready? && fingerprint == expected

      @selection.apply!(statuses:, reason:, expected: before, action_run_id:)
    end
  end
end
