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

    validate_objects(payload['artists'], 'artists')
    %w[images thumbnails].each do |key|
      validate_objects(payload[key], key) { |image| valid_image?(image) }
    end
    %w[album attributes external_ids linked_from relationships].each do |key|
      errors.add(:payload, "#{key}はオブジェクトで入力してください") unless payload[key].nil? || payload[key].is_a?(Hash)
    end
    return if errors[:payload].any?

    validate_objects(payload['tracks'], 'tracks') if is_a?(YtmusicAlbum)
    errors.add(:payload, 'Spotifyのアルバムまたは曲目の形式が不正です') if is_a?(SpotifyAlbum) && !SpotifyApi::Response.valid_catalog_item?(payload)
    %w[tracks albums].each { |key| validate_collection(payload.dig('relationships', key), 'data') }
    artwork = payload.dig('attributes', 'artwork')
    errors.add(:payload, 'artworkの形式が不正です') unless artwork.nil? || valid_image?(artwork)
  end

  def valid_image?(image)
    image.is_a?(Hash) && (image['url'].nil? || image['url'].is_a?(String))
  end

  def validate_objects(items, key)
    return if items.nil? || (items.is_a?(Array) && items.all? { |item| item.is_a?(Hash) && (!block_given? || yield(item)) })

    errors.add(:payload, "#{key}の配列の形式が不正です")
  end

  def validate_collection(collection, key)
    return if collection.nil?
    return errors.add(:payload, "#{key}を含むオブジェクトが必要です") unless collection.is_a?(Hash) && collection[key].is_a?(Array)

    validate_objects(collection[key], key)
  end
end
