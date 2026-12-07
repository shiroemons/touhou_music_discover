# frozen_string_literal: true

require 'test_helper'
require 'capybara/rails'

# Chrome 158 は、保存領域を消す命令の origin に '*' を受け付けない。Capybara 3.40.0 は毎回の後片付けで '*' を送るため、
# テストが必ずエラーになる。修正（teamcapybara/capybara#2868）を含む版が出たら、Capybara を上げてこれを消す。
module ChromeStorageReset
  private

  def execute_cdp(cmd, params = {})
    params = params.merge(origin: Capybara.current_session.server.base_url) if params[:origin] == '*'
    super
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageReset)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
