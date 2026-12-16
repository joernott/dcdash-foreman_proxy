# frozen_string_literal: true

require 'test_helper'

# A dcdash with the Kea HA pair dhcp4-a/dhcp4-b, a single server dhcp4-c and a DHCPv6 server.
module DhcpTestHelper
  include DcdashTestHelper

  SERVERS = '/api/v1/dhcp/servers'
  A = "#{SERVERS}/dhcp4-a"
  C = "#{SERVERS}/dhcp4-c"

  SUBNET1 = { 'id' => 1, 'prefix' => '192.0.2.0/24', 'pools' => ['192.0.2.100-192.0.2.200'],
              'options' => [{ 'name' => 'routers', 'code' => 3, 'data' => '192.0.2.1' },
                            { 'name' => 'domain-name-servers', 'code' => 6, 'data' => '192.0.2.53, 192.0.2.54' },
                            { 'name' => 'domain-name', 'code' => 15, 'data' => 'example.com' }] }.freeze
  SUBNET2 = { 'id' => 2, 'prefix' => '198.51.100.0/25', 'pools' => ['198.51.100.10 - 198.51.100.20'] }.freeze
  SUBNET3 = { 'id' => 7, 'prefix' => '203.0.113.0/24', 'pools' => [] }.freeze

  def stub_servers
    stub_request(:get, api(SERVERS)).to_return(json('servers' => [
                                                      { 'name' => 'dhcp4-a', 'family' => 'v4', 'haGroup' => 'ha1' },
                                                      { 'name' => 'dhcp4-b', 'family' => 'v4', 'haGroup' => 'ha1' },
                                                      { 'name' => 'dhcp6', 'family' => 'v6' },
                                                      { 'name' => 'dhcp4-c', 'family' => 'v4' }
                                                    ]))
    stub_request(:get, api("#{A}/subnets")).to_return(json('subnets' => [SUBNET1, SUBNET2]))
    stub_request(:get, api("#{C}/subnets")).to_return(json('subnets' => [SUBNET3, SUBNET1.merge('id' => 99)]))
  end

  def reservation(id, mac, ip, extra = {})
    { 'id' => id, 'version' => "v#{id}", 'subnetId' => 1, 'identifierType' => 'hw-address', 'identifier' => mac,
      'ipAddresses' => [ip], 'readOnly' => false }.merge(extra)
  end

  def lease(ip, mac, extra = {})
    { 'ipAddress' => ip, 'hwAddress' => mac, 'subnetId' => 1, 'state' => 'assigned', 'validLifetime' => 3600,
      'expires' => '2026-12-16T12:00:00Z' }.merge(extra)
  end

  def stub_reservations(list, subnet = 1, server = A)
    stub_request(:get, api("#{server}/reservations")).with(query: { 'subnet' => subnet.to_s })
                                                     .to_return(json('reservations' => list))
  end

  def stub_leases(list, subnet = 1, server = A, truncated: false)
    stub_request(:get, api("#{server}/leases")).with(query: { 'subnet' => subnet.to_s })
                                               .to_return(json('leases' => list, 'truncated' => truncated))
  end

  def stub_lease_search(key, value, list, server = A)
    stub_request(:get, api("#{server}/leases")).with(query: { 'by' => key, 'q' => value })
                                               .to_return(json('leases' => list))
  end
end
