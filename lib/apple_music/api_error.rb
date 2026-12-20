# frozen_string_literal: true

module AppleMusic
  class ApiError < StandardError
    attr_reader :response, :status

    def initialize(message, response = nil)
      @response = response
      @status = response&.status
      super("Apple Music HTTP #{status}: #{message}")
    end
  end
end
