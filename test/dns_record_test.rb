# frozen_string_literal: true

require 'test_helper'
require 'dns/dns'
require 'dns/dependency_injection'
require 'dns/dns_api'

class DnsRecordTest < Test::Unit::TestCase
  include DcdashTestHelper
  include Rack::Test::Methods

  CF = '/api/v1/dns/providers/cf/zones/example.com/records'
  REV = '/api/v1/dns/providers/bind/zones/2.0.192.in-addr.arpa/records'

  def setup
    @zones = mock('zones')
    @zones.stubs(:find).with { |name| name.to_s.chomp('.').end_with?('example.com') }.returns(['cf', 'example.com'])
    @zones.stubs(:find).with { |name| name.to_s.end_with?('in-addr.arpa') }.returns(['bind', '2.0.192.in-addr.arpa'])
    @record = Proxy::Dns::Dcdash::Record.new(client, @zones, 0)
  end

  def app
    app = Proxy::Dns::Api.new
    app.helpers.server = @record
    app
  end

  def lookup(path, name, type, records, version = '5')
    stub_request(:get, api(path)).with(query: { 'name' => name, 'type' => type })
                                 .to_return(json('records' => records, 'version' => version))
  end

  def test_create_a
    lookup(CF, 'host.example.com', 'A', [])
    stub = stub_request(:post, api(CF))
           .with(body: { 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.10', 'ttl' => 0, 'version' => '5' })
           .to_return(json({}, 201))
    assert_true @record.create_a_record('host.example.com', '192.0.2.10')
    assert_requested stub
  end

  def test_create_a_with_ttl
    @record = Proxy::Dns::Dcdash::Record.new(client, @zones, 3600)
    lookup(CF, 'host.example.com', 'A', [])
    stub = stub_request(:post, api(CF)).with(body: hash_including('ttl' => 3600)).to_return(json({}, 201))
    @record.create_a_record('host.example.com', '192.0.2.10')
    assert_requested stub
  end

  def test_create_a_exists_already
    lookup(CF, 'host.example.com', 'A', [{ 'id' => '1', 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.10' }])
    assert_nil @record.create_a_record('host.example.com', '192.0.2.10')
    assert_not_requested :post, api(CF)
  end

  def test_create_a_collision
    lookup(CF, 'host.example.com', 'A', [{ 'id' => '1', 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.11' }])
    assert_raise(Proxy::Dns::Collision) { @record.create_a_record('host.example.com', '192.0.2.10') }
  end

  def test_create_aaaa_compares_addresses
    lookup(CF, 'host.example.com', 'AAAA', [{ 'id' => '1', 'name' => 'host.example.com', 'type' => 'AAAA', 'content' => '2001:db8:0::1' }])
    assert_nil @record.create_aaaa_record('host.example.com', '2001:db8::1')
  end

  def test_create_retries_when_the_zone_changed
    stub_request(:get, api(CF)).with(query: hash_including({}))
                               .to_return(json('records' => [], 'version' => '5'), json('records' => [], 'version' => '5'),
                                          json('records' => [], 'version' => '6'))
    stub_request(:post, api(CF)).to_return(error(409, 'conflict'), json({}, 201))
    assert_true @record.create_a_record('host.example.com', '192.0.2.10')
    assert_requested :post, api(CF), body: hash_including('version' => '5'), times: 1
    assert_requested :post, api(CF), body: hash_including('version' => '6'), times: 1
  end

  def test_create_gives_up_after_three_conflicts
    lookup(CF, 'host.example.com', 'A', [])
    stub_request(:post, api(CF)).to_return(error(409, 'conflict'))
    assert_raise(Proxy::Dns::Error) { @record.create_a_record('host.example.com', '192.0.2.10') }
    assert_requested :post, api(CF), times: 3
  end

  def test_create_exists_is_a_collision
    lookup(CF, 'host.example.com', 'A', [])
    stub_request(:post, api(CF)).to_return(error(409, 'exists'))
    assert_raise(Proxy::Dns::Collision) { @record.create_a_record('host.example.com', '192.0.2.10') }
  end

  def test_create_ptr
    lookup(REV, '10.2.0.192.in-addr.arpa', 'PTR', [])
    stub = stub_request(:post, api(REV))
           .with(body: hash_including('name' => '10.2.0.192.in-addr.arpa', 'type' => 'PTR', 'content' => 'host.example.com.'))
           .to_return(json({}, 201))
    @record.create_ptr_record('host.example.com', '10.2.0.192.in-addr.arpa')
    assert_requested stub
  end

  def test_create_ptr_exists_already
    lookup(REV, '10.2.0.192.in-addr.arpa', 'PTR',
           [{ 'id' => '1', 'name' => '10.2.0.192.in-addr.arpa.', 'type' => 'PTR', 'content' => 'host.example.com.' }])
    assert_nil @record.create_ptr_record('host.example.com', '10.2.0.192.in-addr.arpa')
  end

  def test_create_cname_and_srv
    lookup(CF, 'www.example.com', 'CNAME', [])
    lookup(CF, '_ldap._tcp.example.com', 'SRV', [])
    cname = stub_request(:post, api(CF)).with(body: hash_including('type' => 'CNAME', 'content' => 'host.example.com.'))
                                        .to_return(json({}, 201))
    srv = stub_request(:post, api(CF)).with(body: hash_including('type' => 'SRV', 'content' => '0 5 389 dc.example.com.'))
                                      .to_return(json({}, 201))
    @record.create_cname_record('www.example.com', 'host.example.com')
    @record.create_srv_record('_ldap._tcp.example.com', '0 5 389 dc.example.com')
    assert_requested cname
    assert_requested srv
  end

  def test_remove
    lookup(CF, 'host.example.com', 'A', [
             { 'id' => 'a/1', 'version' => 'v1', 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.10' },
             { 'id' => 'a/2', 'version' => 'v2', 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.11' },
             { 'id' => 'a/3', 'version' => 'v3', 'name' => 'host.example.com', 'type' => 'A', 'content' => '192.0.2.12',
               'readOnly' => true }
           ])
    one = stub_request(:delete, api("#{CF}/a%2F1")).with(query: { 'version' => 'v1' }).to_return(status: 204)
    two = stub_request(:delete, api("#{CF}/a%2F2")).with(query: { 'version' => 'v2' }).to_return(status: 204)
    assert_true @record.remove_a_record('host.example.com')
    assert_requested one
    assert_requested two
  end

  def test_remove_not_found
    lookup(CF, 'host.example.com', 'A', [])
    assert_raise(Proxy::Dns::NotFound) { @record.remove_a_record('host.example.com') }
  end

  def test_no_zone
    @zones.stubs(:find).with('host.example.org').raises(Proxy::Dns::Error, 'no zone')
    assert_raise(Proxy::Dns::Error) { @record.create_a_record('host.example.org', '192.0.2.10') }
  end

  def test_dcdash_unavailable
    stub_request(:get, api(CF)).with(query: hash_including({})).to_return(error(502, 'unavailable'))
    assert_raise(Proxy::Dns::Error) { @record.create_a_record('host.example.com', '192.0.2.10') }
  end

  # Through the smart proxy's DNS API, as Foreman calls it.

  def test_api_create_and_collision
    lookup(CF, 'host.example.com', 'A', [])
    stub_request(:post, api(CF)).to_return(json({}, 201))
    post '/', 'fqdn' => 'host.example.com', 'value' => '192.0.2.10', 'type' => 'A'
    assert_equal 200, last_response.status, last_response.body

    lookup(CF, 'other.example.com', 'A', [{ 'id' => '1', 'name' => 'other.example.com', 'type' => 'A', 'content' => '192.0.2.99' }])
    post '/', 'fqdn' => 'other.example.com', 'value' => '192.0.2.10', 'type' => 'A'
    assert_equal 409, last_response.status
  end

  def test_api_delete_ptr
    lookup(REV, '10.2.0.192.in-addr.arpa', 'PTR',
           [{ 'id' => 'p', 'version' => '9', 'name' => '10.2.0.192.in-addr.arpa', 'type' => 'PTR', 'content' => 'host.example.com.' }])
    stub_request(:delete, api("#{REV}/p")).with(query: { 'version' => '9' }).to_return(status: 204)
    delete '/10.2.0.192.in-addr.arpa'
    assert_equal 200, last_response.status, last_response.body

    lookup(REV, '11.2.0.192.in-addr.arpa', 'PTR', [])
    delete '/11.2.0.192.in-addr.arpa'
    assert_equal 404, last_response.status
  end
end

class DnsPluginConfigurationTest < Test::Unit::TestCase
  def test_default_settings
    assert_equal({ :providers => [], :zones => {}, :timeout => 30, :zone_cache_seconds => 300 },
                 Proxy::Dns::Dcdash::Plugin.default_settings)
  end

  def provider(extra = {})
    container = Proxy::DependencyInjection::Container.new
    settings = { :url => 'https://dcdash.test', :token => 'dcd_x', :providers => ['cf'], :zones => { 'a.example' => 'cf' },
                 :dns_ttl => 86_400, :timeout => 5, :zone_cache_seconds => 10 }.merge(extra)
    Proxy::Dns::Dcdash::PluginConfiguration.new.load_dependency_injection_wirings(container, settings)
    [container.get_dependency(:dns_provider), container]
  end

  def test_wiring
    record, container = provider(:ttl => 600)
    assert_instance_of Proxy::Dns::Dcdash::Record, record
    assert_equal 600, record.ttl_seconds
    assert_equal 5, record.client.timeout
    assert_same record.zones, container.get_dependency(:dns_provider).zones
  end

  def test_ttl
    assert_equal 86_400, provider.first.ttl_seconds
    assert_equal 0, provider(:ttl => 0).first.ttl_seconds
  end
end
