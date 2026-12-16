# frozen_string_literal: true

require 'dhcp_test_helper'

class DhcpSubnetsTest < Test::Unit::TestCase
  include DhcpTestHelper

  def setup
    stub_servers
  end

  def subnets(**opts)
    Proxy::DHCP::Dcdash::Subnets.new(client, **opts)
  end

  def test_one_server_of_each_ha_group
    all = subnets.all
    assert_equal %w[192.0.2.0 198.51.100.0 203.0.113.0], all.keys.sort
    assert_equal ['dhcp4-a', 1], [all['192.0.2.0'].server, all['192.0.2.0'].id]
    assert_equal ['dhcp4-c', 7], [all['203.0.113.0'].server, all['203.0.113.0'].id]
    assert_not_requested :get, api("#{SERVERS}/dhcp4-b/subnets")
    assert_not_requested :get, api("#{SERVERS}/dhcp6/subnets")
  end

  def test_subnet_options
    s = subnets.all['192.0.2.0'].subnet
    assert_equal '255.255.255.0', s.netmask
    assert_equal ['192.0.2.1'], s.options[:routers]
    assert_equal ['192.0.2.53', '192.0.2.54'], s.options[:domain_name_servers]
    assert_equal 'example.com', s.options[:domain_name]
    assert_equal ['192.0.2.100', '192.0.2.200'], s.options[:range]
    assert_equal ['198.51.100.10', '198.51.100.20'], subnets.all['198.51.100.0'].subnet.options[:range]
    assert_equal '255.255.255.128', subnets.all['198.51.100.0'].subnet.netmask
  end

  def test_servers_setting
    all = subnets(servers: %w[dhcp4-c nothere]).all
    assert_equal ['dhcp4-c', 99], [all['192.0.2.0'].server, all['192.0.2.0'].id]
    assert_not_requested :get, api("#{A}/subnets")
  end

  def test_find
    s = subnets
    assert_equal 1, s.find('192.0.2.0').id
    assert_equal 1, s.find('192.0.2.77').id
    assert_equal 2, s.find('198.51.100.5').id
    assert_nil s.find('198.51.100.200')
    assert_nil s.find('not an address')
  end

  def test_unavailable_server
    stub_request(:get, api("#{A}/subnets")).to_return(error(502, 'unavailable'))
    assert_equal %w[192.0.2.0 203.0.113.0], subnets.all.keys.sort
  end

  def test_cache
    s = subnets(cache_seconds: 60)
    s.all
    s.find('192.0.2.1')
    assert_requested :get, api(SERVERS), times: 1
    s.reload
    s.all
    assert_requested :get, api(SERVERS), times: 2
  end
end
