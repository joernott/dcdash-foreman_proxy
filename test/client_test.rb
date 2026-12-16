# frozen_string_literal: true

require 'test_helper'

class ClientTest < Test::Unit::TestCase
  include DcdashTestHelper

  def test_get_sends_the_token_and_the_query
    stub_request(:get, api('/api/v1/dns/providers/cf/zones/example.com/records'))
      .with(query: { 'name' => 'a.example.com', 'type' => 'A' }, **with_auth)
      .to_return(json('records' => [], 'version' => '7'))
    data = client.get('/api/v1/dns/providers/cf/zones/example.com/records', 'name' => 'a.example.com', 'type' => 'A', 'x' => nil)
    assert_equal({ 'records' => [], 'version' => '7' }, data)
  end

  def test_post_sends_json
    stub_request(:post, api('/api/v1/x'))
      .with(body: { 'a' => 1 }, headers: { 'Content-Type' => 'application/json' })
      .to_return(json({ 'id' => 'z' }, 201))
    assert_equal({ 'id' => 'z' }, client.post('/api/v1/x', 'a' => 1))
  end

  def test_empty_body
    stub_request(:delete, api('/api/v1/x/1')).with(query: { 'version' => '3' }).to_return(status: 204)
    assert_nil client.delete('/api/v1/x/1', 'version' => '3')
  end

  def test_url_with_path
    stub_request(:get, 'https://host.test/dcdash/api/v1/x').to_return(json({}))
    client(:url => 'https://host.test/dcdash/').get('/api/v1/x')
  end

  def test_error_body
    stub_request(:post, api('/api/v1/x')).to_return(error(409, 'conflict', 'the zone changed'))
    e = assert_raise(Proxy::Dcdash::Error) { client.post('/api/v1/x', {}) }
    assert_equal 409, e.status
    assert_equal 'conflict', e.code
    assert_match(/the zone changed/, e.message)
    assert_false e.not_found?
  end

  def test_not_json
    stub_request(:get, api('/api/v1/x')).to_return(status: 502, body: '<html>bad gateway</html>')
    e = assert_raise(Proxy::Dcdash::Error) { client.get('/api/v1/x') }
    assert_equal 502, e.status
    assert_nil e.code
  end

  def test_connection_error
    stub_request(:get, api('/api/v1/x')).to_raise(Errno::ECONNREFUSED)
    e = assert_raise(Proxy::Dcdash::Error) { client.get('/api/v1/x') }
    assert_nil e.status
    assert_match(%r{GET /api/v1/x}, e.message)
  end

  def test_token_file
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'token')
      File.write(file, "dcd_from_file\n# comment\n")
      assert_equal 'dcd_from_file', Proxy::Dcdash::Client.token(:token_file => file)
      assert_equal 'dcd_direct', Proxy::Dcdash::Client.token(:token => 'dcd_direct', :token_file => file)
    end
  end

  def test_missing_token
    assert_raise(ArgumentError) { Proxy::Dcdash::Client.new(:url => URL) }
  end

  def test_bad_url
    assert_raise(ArgumentError) { Proxy::Dcdash::Client.new(:url => 'dcdash.test', :token => TOKEN) }
  end

  def test_escape
    assert_equal '0.2.192.in-addr.arpa', Proxy::Dcdash::Client.escape('0.2.192.in-addr.arpa')
    assert_equal 'a%2Fb%20c%3D', Proxy::Dcdash::Client.escape('a/b c=')
  end
end
