# frozen_string_literal: true

module YtMusic
  class Response
    attr_reader :data

    # dig は途中に配列以外の値などが混じると例外になる。期待する型の項目だけを読む。
    def self.value(data, type, *path)
      path.each do |key|
        return unless data.is_a?(key.is_a?(Integer) ? Array : Hash)

        data = data[key]
      end
      data if data.is_a?(type)
    end

    def self.items(data, *path)
      Array(value(data, Array, *path)).grep(Hash)
    end

    def initialize(raw_response)
      @data = parser(raw_response)
    end

    private

    def parser(response)
      result = {}
      raise ArgumentError, "YouTube Music response must be a Hash, got #{response.class}" unless response.is_a?(Hash)

      contents = Response.items(response, 'contents', 'tabbedSearchResultsRenderer', 'tabs', 0, 'tabRenderer', 'content', 'sectionListRenderer', 'contents')

      contents.each do |content|
        ctx = content['musicShelfRenderer']
        next if ctx.blank?

        category = Response.value(ctx, String, 'title', 'runs', 0, 'text')
        case category
        when 'アルバム', 'Albums'
          result[:albums] ||= []
          result[:albums] += Response.items(ctx, 'contents').filter_map do |item|
            renderer = Response.value(item, Hash, 'musicResponsiveListItemRenderer')
            SimpleAlbum.new(renderer) if renderer
          end
        when '曲', 'Songs'
          result[:songs] ||= []
          result[:songs] += Response.items(ctx, 'contents').filter_map do |item|
            renderer = Response.value(item, Hash, 'musicResponsiveListItemRenderer')
            SimpleSong.new(renderer) if renderer
          end
        end
      end
      result
    end
  end
end
