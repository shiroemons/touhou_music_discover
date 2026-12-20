# frozen_string_literal: true

require 'faraday'
require 'faraday/net_http'

module AppleMusic
  class Client
    API_URI = 'https://api.music.apple.com/v1/'

    def initialize(config)
      @config = config
    end

    def get(path, params = {})
      request(require_body: true) { connection.get(path, params) }
    end

    def post(path, body = {})
      request { connection.post(path, body) }
    end

    private

    attr_reader :config

    def connection
      @connection ||= ExternalApi::Connection.build(:apple_music, url: API_URI, adapter: config.adapter) do |conn|
        conn.request :json
        conn.response :json, content_type: /\bjson$/
        # Proc を渡すとリクエストごとに評価されるため、JWT の期限切れ後も
        # 更新されたトークンが使われる（コネクション生成時の値に固定されない）。
        conn.request :authorization, 'Bearer', -> { config.authentication_token }
      end
    end

    def request(require_body: false)
      response = yield
      case response.status
      when 200..299
        return if response.status == 204 && !require_body
        raise ApiError.new('Invalid Apple Music response', response) unless valid_body?(response.body)

        response.body
      when 401
        raise ApiError.new('Unauthorized. Please check your authentication credentials.', response)
      when 404
        raise ApiError.new('Resource not found.', response)
      when 429
        raise ApiError.new('Rate limit exceeded. Please try again later.', response)
      else
        errors = response.body['errors'] if response.body.is_a?(Hash)
        detail = errors.first['detail'] if errors.is_a?(Array) && errors.first.is_a?(Hash)
        raise ApiError.new(detail.presence || 'Request failed', response)
      end
    rescue Faraday::ParsingError => e
      raise ApiError.new('Invalid JSON', e.response)
    end

    def valid_body?(body)
      return false unless body.is_a?(Hash)

      if body.key?('results')
        results = body['results']
        return results.is_a?(Hash) && results.values.all? { it.is_a?(Hash) && valid_body?(it) }
      end

      valid_resources?(body['data'])
    end

    def valid_resources?(data)
      data.is_a?(Array) && data.all? do |item|
        next false unless item.is_a?(Hash) && item['id'].is_a?(String) && item['id'].present?
        next false unless valid_attributes?(item['attributes'])

        relationships = item['relationships']
        next true if relationships.nil?
        next false unless relationships.is_a?(Hash)

        relationships.slice('albums', 'tracks').values.all? do |relation|
          relation.is_a?(Hash) && valid_resources?(relation['data'])
        end
      end
    end

    def valid_attributes?(attributes)
      return true if attributes.nil?
      return false unless attributes.is_a?(Hash)

      %w[discNumber trackNumber trackCount durationInMillis].all? { |key| attributes[key].nil? || attributes[key].is_a?(Integer) }
    end
  end
end
