# frozen_string_literal: true

require 'test_helper'

module Admin
  class BaseControllerTest < ActionDispatch::IntegrationTest
    test 'requires both admin credentials and accepts matching credentials' do
      with_admin_auth_settings('ADMIN_USERNAME' => 'admin', 'ADMIN_PASSWORD' => 'secret') do
        [admin_root_url, admin_original_usage_url, admin_circle_totals_url].each do |url|
          get url

          assert_response :unauthorized, url

          get url, headers: basic_auth_headers('admin', 'secret')

          assert_response :success, url
        end
      end
    end

    test 'rejects authentication when either credential is missing' do
      [
        { 'ADMIN_USERNAME' => nil, 'ADMIN_PASSWORD' => 'secret' },
        { 'ADMIN_USERNAME' => 'admin', 'ADMIN_PASSWORD' => nil }
      ].each do |credentials|
        with_admin_auth_settings(credentials) do
          get admin_root_url, headers: basic_auth_headers('admin', 'secret')

          assert_response :unauthorized
        end
      end
    end

    test 'requires authentication when the disable setting is absent' do
      previous_auth_disabled = Rails.application.config.x.admin_auth_disabled
      Rails.application.config.x.admin_auth_disabled = ActiveSupport::OrderedOptions.new
      previous_username = ENV.fetch('ADMIN_USERNAME', nil)
      previous_password = ENV.fetch('ADMIN_PASSWORD', nil)
      ENV['ADMIN_USERNAME'] = 'admin'
      ENV['ADMIN_PASSWORD'] = 'secret'

      assert_instance_of ActiveSupport::OrderedOptions, Rails.application.config.x.admin_auth_disabled

      get admin_root_url

      assert_response :unauthorized

      get admin_root_url, headers: basic_auth_headers('admin', 'secret')

      assert_response :success
    ensure
      ENV['ADMIN_USERNAME'] = previous_username
      ENV['ADMIN_PASSWORD'] = previous_password
      Rails.application.config.x.admin_auth_disabled = previous_auth_disabled
    end

    test 'reads times in Japan time only while handling admin requests' do
      zone_inside = Admin::BaseController.new.send(:use_admin_time_zone) { Time.zone.name }

      assert_equal 'Asia/Tokyo', zone_inside
      assert_equal 'UTC', Time.zone.name
    end

    private

    def with_admin_auth_settings(overrides)
      previous_env = overrides.to_h { |key, _value| [key, ENV.fetch(key, nil)] }
      previous_auth_disabled = Rails.application.config.x.admin_auth_disabled
      overrides.each { |key, value| ENV[key] = value }
      Rails.application.config.x.admin_auth_disabled = false

      yield
    ensure
      previous_env&.each { |key, value| ENV[key] = value }
      Rails.application.config.x.admin_auth_disabled = previous_auth_disabled
    end

    def basic_auth_headers(username, password)
      { 'Authorization' => ActionController::HttpAuthentication::Basic.encode_credentials(username, password) }
    end
  end
end
