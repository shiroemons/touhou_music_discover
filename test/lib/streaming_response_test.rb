# frozen_string_literal: true

require 'test_helper'

class StreamingResponseTest < ActiveSupport::TestCase
  test '各サービスのエラー応答は形式を問わずHTTP状態を維持する' do
    config = Struct.new(:adapter, :authentication_token, :access_token).new(:net_http, 'stub', 'stub')
    apple = AppleMusic::Client.new(config)
    spotify = SpotifyApi::Client.new(config)
    responses = [
      [400, 'text/html', '<html>'], [400, 'text/plain', 'failed'], [400, 'application/json', '{"error":"failed"}'],
      [400, 'application/json', '{'], [200, 'application/json', ''], [200, 'application/json', '[]'], [204, 'application/json', '']
    ]
    [
      [AppleMusic::ApiError, 'https://api.music.apple.com/v1/test', -> { apple.get('test') }],
      [SpotifyApi::ApiError, 'https://api.spotify.com/v1/test', -> { spotify.get('test') }],
      [LineMusic::ApiError, %r{music.line.me/api2/album/test/tracks}, -> { LineMusic::Album.tracks('test') }]
    ].each do |exception, url, fetch|
      responses.each do |status, type, body|
        stub_request(:get, url).to_return(status:, body:, headers: { 'Content-Type' => type })
        error = assert_raises(exception, &fetch)

        assert_equal status, error.status
      end
    end
  end

  test 'Apple Musicの関連アルバムが不正なら成功応答でもHTTP状態を付けて拒否する' do
    config = Struct.new(:adapter, :authentication_token).new(:net_http, 'stub')
    client = AppleMusic::Client.new(config)
    ['invalid', { data: 'invalid' }, { data: [nil] }, { data: [{ id: 'album', attributes: { trackCount: [] } }] }].each do |albums|
      body = { data: [{ id: 'song', relationships: { albums: } }] }.to_json
      stub_request(:get, 'https://api.music.apple.com/v1/catalog/jp/songs').to_return(body:, headers: { 'Content-Type' => 'application/json' })

      error = assert_raises(AppleMusic::ApiError) { client.get('catalog/jp/songs') }

      assert_equal 200, error.status
    end
  end

  test 'Spotifyの検索結果や識別子が不正なら成功応答でもHTTP状態を付けて拒否する' do
    config = Struct.new(:adapter, :access_token).new(:net_http, 'stub')
    client = SpotifyApi::Client.new(config)
    [
      ['search', { albums: { items: 'invalid' } }],
      ['search', { albums: { items: [nil] } }],
      ['albums/1', { external_ids: [] }],
      ['albums/1/tracks', { items: [{ linked_from: [] }] }],
      ['tracks/1', { track_number: [] }],
      ['tracks/1', { error: 'failed' }]
    ].each do |path, response|
      stub_request(:get, "https://api.spotify.com/v1/#{path}").to_return(body: response.to_json, headers: { 'Content-Type' => 'application/json' })

      error = assert_raises(SpotifyApi::ApiError) { client.get(path) }

      assert_equal 200, error.status
    end
  end

  test 'LINE MUSICでは結果欠落と検索結果ゼロ件を区別する' do
    url = %r{music.line.me/api2/search/albums}
    headers = { 'Content-Type' => 'application/json' }
    stub_request(:get, url).to_return(body: '{"response":{}}', headers:)

    assert_raises(LineMusic::ApiError) { LineMusic::Album.search('song') }
    stub_request(:get, url).to_return(body: '{"response":{"result":{"albumTotalCount":0}}}', headers:)

    assert_equal 0, LineMusic::Album.search('song').total
  end
end
