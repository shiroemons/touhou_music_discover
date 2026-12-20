# frozen_string_literal: true

module YtMusic
  class Artist < Base
    attr_reader :name, :browse_id, :url

    def initialize(content)
      @name = Response.value(content, String, 'text')
      browse_id = Response.value(content, String, 'navigationEndpoint', 'browseEndpoint', 'browseId')
      @browse_id = browse_id if browse_id
      @url = "https://music.youtube.com/channel/#{browse_id}" if browse_id
      super()
    end
  end
end
