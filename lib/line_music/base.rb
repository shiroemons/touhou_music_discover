# frozen_string_literal: true

module LineMusic
  class Base
    class << self
      def find(id, type)
        type_class = LineMusic.const_get(type.singularize.capitalize)
        path = "#{type}/#{id}.v1"
        result, status = fetch_result(path)
        item = result[type]
        return if item.nil? || item == []

        build_item(type_class, item.is_a?(Array) ? item.first : item, status)
      end

      def search(query, type, start: 1, display: 100, sort: 'POPULAR')
        query = CGI.escape query
        path = "search/#{type}s.v1?query=#{query}&start=#{start}&display=#{display}&sort=#{sort}"
        collection(path, type)
      end

      private

      def fetch_result(path)
        response = LineMusic.get(path)
        envelope = response.body['response'] if response.body.is_a?(Hash)
        result = envelope['result'] if envelope.is_a?(Hash)
        raise ApiError, response.status unless response.success? && result.is_a?(Hash)

        [result, response.status]
      rescue Faraday::ParsingError => e
        raise ApiError, e.response_status
      end

      def build_item(type_class, item, status)
        raise ApiError, status unless item.is_a?(Hash)

        type_class.new(item)
      rescue TypeError, ArgumentError, NoMethodError
        raise ApiError, status
      end

      def collection(path, type)
        result, status = fetch_result(path)
        items = result["#{type}s"]
        total = result["#{type}TotalCount"]
        raise ApiError, status unless total.nil? || total.is_a?(Integer)

        items = [] if total&.zero? && items.nil?

        raise ApiError, status unless items.is_a?(Array)

        type_class = LineMusic.const_get(type.capitalize)
        records = items.map { |item| build_item(type_class, item, status) }
        records.define_singleton_method(:total) { total || size }
        records
      end
    end
  end
end
