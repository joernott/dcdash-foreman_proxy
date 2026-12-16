# frozen_string_literal: true

ENV['RACK_ENV'] = 'test'

require 'test/unit'
require 'mocha/test_unit'
require 'rack/test'
require 'webmock/test_unit'
require 'json'
require 'fileutils'
require 'tmpdir'

require 'smart_proxy_for_testing'

# The log directory of smart_proxy_for_testing, in this repository.
FileUtils.mkdir_p File.dirname(Proxy::SETTINGS.log_file)

require 'smart_proxy_dcdash'
Proxy::Dns::Dcdash::PluginConfiguration.new.load_classes
Proxy::DHCP::Dcdash::PluginConfiguration.new.load_classes

WebMock.disable_net_connect!

# Helpers for the tests: a dcdash at https://dcdash.test with the token dcd_test.
module DcdashTestHelper
  URL = 'https://dcdash.test'
  TOKEN = 'dcd_test'

  def client(extra = {})
    Proxy::Dcdash::Client.new({ :url => URL, :token => TOKEN }.merge(extra))
  end

  def api(path)
    "#{URL}#{path}"
  end

  def json(body, status = 200)
    { :status => status, :body => JSON.generate(body), :headers => { 'Content-Type' => 'application/json' } }
  end

  def error(status, code, message = code)
    json({ 'error' => { 'code' => code, 'message' => message } }, status)
  end

  def with_auth
    { :headers => { 'Authorization' => "Bearer #{TOKEN}" } }
  end
end
