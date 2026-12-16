# frozen_string_literal: true

require 'test_helper'

class DnsZonesTest < Test::Unit::TestCase
  include DcdashTestHelper

  def setup
    stub_request(:get, api('/api/v1/dns/providers'))
      .to_return(json('providers' => [{ 'name' => 'cf' }, { 'name' => 'bind' }, { 'name' => 'ad' }]))
    stub_request(:get, api('/api/v1/dns/providers/cf/zones'))
      .to_return(json('zones' => [{ 'name' => 'example.com' }, { 'name' => 'split.example' }]))
    stub_request(:get, api('/api/v1/dns/providers/bind/zones'))
      .to_return(json('zones' => [{ 'name' => '2.0.192.in-addr.arpa.' }, { 'name' => 'lab.example.com' },
                                  { 'name' => 'split.example' }]))
    stub_request(:get, api('/api/v1/dns/providers/ad/zones')).to_return(error(502, 'unavailable'))
  end

  def zones(**opts)
    Proxy::Dns::Dcdash::Zones.new(client, **opts)
  end

  def test_longest_suffix
    z = zones
    assert_equal ['cf', 'example.com'], z.find('host.example.com')
    assert_equal ['cf', 'example.com'], z.find('example.com.')
    assert_equal ['bind', 'lab.example.com'], z.find('Host.Lab.Example.Com')
    assert_equal ['bind', '2.0.192.in-addr.arpa'], z.find('10.2.0.192.in-addr.arpa')
  end

  def test_no_zone
    assert_raise(Proxy::Dns::Error) { zones.find('host.example.org') }
  end

  def test_zone_in_two_providers
    assert_equal ['cf', 'split.example'], zones.find('a.split.example')
    assert_equal ['bind', 'split.example'], zones(pinned: { 'split.example.' => 'bind' }).find('a.split.example')
    assert_raise(Proxy::Dns::Error) { zones(pinned: { 'split.example' => 'ad' }).find('a.split.example') }
  end

  def test_providers_setting
    z = zones(providers: %w[bind gone])
    assert_equal ['bind', 'split.example'], z.find('a.split.example')
    assert_raise(Proxy::Dns::Error) { z.find('host.example.com') }
    assert_not_requested :get, api('/api/v1/dns/providers/cf/zones')
  end

  def test_cache
    z = zones(cache_seconds: 300)
    z.find('host.example.com')
    z.find('host.lab.example.com')
    assert_requested :get, api('/api/v1/dns/providers'), times: 1
    z.reload
    z.find('host.example.com')
    assert_requested :get, api('/api/v1/dns/providers'), times: 2
  end
end
