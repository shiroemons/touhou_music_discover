# frozen_string_literal: true

# 旧版で未取得の項目は許容し、取得済みの項目は参照側が読める構造に限定する。
module StreamingPayload
  extend ActiveSupport::Concern

  included do
    validate :validate_payload, if: :will_save_change_to_payload?
  end

  private

  def validate_payload
    return if payload.nil?
    return errors.add(:payload, 'はJSONオブジェクトで入力してください') unless payload.is_a?(Hash)

    %w[images artists thumbnails].each { |key| validate_objects(payload[key], key) }
    %w[album attributes external_ids linked_from relationships].each do |key|
      errors.add(:payload, "#{key}はオブジェクトで入力してください") unless payload[key].nil? || payload[key].is_a?(Hash)
    end
    return if errors[:payload].any?

    validate_objects(payload['tracks'], 'tracks') if is_a?(YtmusicAlbum)
    validate_collection(payload['tracks'], 'items') if is_a?(SpotifyAlbum)
    %w[tracks albums].each { |key| validate_collection(payload.dig('relationships', key), 'data') }
    artwork = payload.dig('attributes', 'artwork')
    errors.add(:payload, 'artworkの形式が不正です') unless artwork.nil? || artwork.is_a?(Hash)
  end

  def validate_objects(items, key)
    return if items.nil? || (items.is_a?(Array) && items.all?(Hash))

    errors.add(:payload, "#{key}はオブジェクトの配列で入力してください")
  end

  def validate_collection(collection, key)
    return if collection.nil?
    return errors.add(:payload, "#{key}を含むオブジェクトが必要です") unless collection.is_a?(Hash) && collection[key].is_a?(Array)

    validate_objects(collection[key], key)
  end
end
