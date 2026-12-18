# frozen_string_literal: true

require 'dhcp_test_helper'
require 'dhcp/dhcp'
require 'dhcp/dependency_injection'
require 'dhcp/dhcp_api'

class DhcpProviderTest < Test::Unit::TestCase
  include DhcpTestHelper
  include Rack::Test::Methods

  MAC = '00:11:22:33:44:55'

  def setup
    stub_servers
    @catalog = Proxy::DHCP::Dcdash::Subnets.new(client)
    @provider = provider
  end

  def provider(managed = [])
    Proxy::DHCP::Dcdash::Provider.new(client, @catalog, managed, Proxy::DHCP::FreeIps.new(60))
  end

  def app
    app = Proxy::DhcpApi.new
    app.helpers.server = @provider
    app
  end

  def test_subnets
    assert_equal %w[192.0.2.0 198.51.100.0 203.0.113.0], @provider.subnets.map(&:network).sort
    assert_equal ['198.51.100.0'], provider(['198.51.100.0/255.255.255.128']).subnets.map(&:network)
    assert_nil provider(['198.51.100.0/255.255.255.128']).find_subnet('192.0.2.0')
    assert_raise(Proxy::DHCP::SubnetNotFound) { @provider.get_subnet('10.0.0.0') }
  end

  def test_all_hosts
    stub_reservations([
                        reservation('r1', 'AA:BB:CC:DD:EE:01', '192.0.2.10', 'hostname' => 'one.example.com',
                                                                             'nextServer' => '192.0.2.5', 'bootFileName' => 'pxelinux.0'),
                        reservation('r2', 'aa:bb:cc:dd:ee:02', '192.0.2.11', 'readOnly' => true),
                        reservation('r3', '01:aa:bb', '192.0.2.12', 'identifierType' => 'client-id'),
                        reservation('r4', 'aa:bb:cc:dd:ee:04', nil, 'ipAddresses' => [])
                      ])
    hosts = @provider.all_hosts('192.0.2.0')
    assert_equal 2, hosts.size
    one, two = hosts
    assert_equal ['one.example.com', '192.0.2.10', 'aa:bb:cc:dd:ee:01'], [one.name, one.ip, one.mac]
    assert_equal({ :hostname => 'one.example.com', :nextServer => '192.0.2.5', :filename => 'pxelinux.0', :deleteable => true },
                 one.options)
    assert_equal ['192.0.2.11', false], [two.name, two.options[:deleteable]]
  end

  def test_all_leases
    stub_leases([lease('192.0.2.150', 'AA:BB:CC:DD:EE:10', 'hostname' => 'dyn'),
                 lease('192.0.2.151', 'aa:bb:cc:dd:ee:11', 'state' => 'expired'),
                 lease('192.0.2.152', '', 'state' => 'declined')], truncated: true)
    leases = @provider.all_leases('192.0.2.0')
    assert_equal 2, leases.size
    assert_equal ['192.0.2.150', 'aa:bb:cc:dd:ee:10', 'active'], [leases[0].ip, leases[0].mac, leases[0].state]
    assert_equal Time.utc(2026, 12, 16, 11), leases[0].starts
    assert_equal 'free', leases[1].state
  end

  def test_find_records_by_ip
    stub_reservations([reservation('r1', MAC, '192.0.2.10')])
    stub_lease_search('ip', '192.0.2.150', [lease('192.0.2.150', 'aa:bb:cc:dd:ee:10')])
    stub_lease_search('ip', '192.0.2.151', [])
    assert_equal [MAC], @provider.find_records_by_ip('192.0.2.0', '192.0.2.10').map(&:mac)
    assert_equal ['aa:bb:cc:dd:ee:10'], @provider.find_records_by_ip('192.0.2.0', '192.0.2.150').map(&:mac)
    assert_empty @provider.find_records_by_ip('192.0.2.0', '192.0.2.151')
  end

  def test_find_record_by_mac
    stub_reservations([reservation('r1', MAC.upcase, '192.0.2.10')])
    stub_lease_search('hw-address', 'aa:bb:cc:dd:ee:10', [lease('192.0.2.150', 'aa:bb:cc:dd:ee:10'),
                                                          lease('198.51.100.12', 'aa:bb:cc:dd:ee:10', 'subnetId' => 2)])
    stub_lease_search('hw-address', 'aa:bb:cc:dd:ee:99', [lease('198.51.100.12', 'aa:bb:cc:dd:ee:99', 'subnetId' => 2)])
    assert_equal '192.0.2.10', @provider.find_record_by_mac('192.0.2.0', MAC).ip
    assert_equal '192.0.2.150', @provider.find_record_by_mac('192.0.2.0', 'AA:BB:CC:DD:EE:10').ip
    assert_nil @provider.find_record_by_mac('192.0.2.0', 'aa:bb:cc:dd:ee:99')
  end

  def test_unused_ip
    stub_reservations([reservation('r1', MAC, '192.0.2.100')])
    stub_leases([lease('192.0.2.101', 'aa:bb:cc:dd:ee:10')])
    stub_lease_search('hw-address', 'aa:bb:cc:dd:ee:77', [])
    Proxy::DHCP::FreeIps.any_instance.stubs(:icmp_pingable?).returns(false)
    Proxy::DHCP::FreeIps.any_instance.stubs(:tcp_pingable?).returns(false)
    # FreeIps starts at a random address of the range; reserved and leased addresses are skipped.
    assert_equal '192.0.2.102', @provider.unused_ip('192.0.2.0', 'aa:bb:cc:dd:ee:77', '192.0.2.100', '192.0.2.102')
    assert_equal '192.0.2.100', @provider.unused_ip('192.0.2.0', MAC, '192.0.2.100', '192.0.2.110')
  end

  def add(extra = {})
    @provider.add_record({ 'name' => 'new.example.com', 'hostname' => 'new.example.com', 'ip' => '192.0.2.20',
                           'mac' => MAC.upcase, 'network' => '192.0.2.0' }.merge(extra))
  end

  def test_add_record
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations"))
           .with(body: { 'subnetId' => 1, 'identifierType' => 'hw-address', 'identifier' => MAC, 'ipAddresses' => ['192.0.2.20'],
                         'hostname' => 'new.example.com', 'nextServer' => '192.0.2.5', 'bootFileName' => 'grub2/grubx64.efi' })
           .to_return(json({}, 201))
    record = add('nextServer' => '192.0.2.5', 'filename' => 'grub2/grubx64.efi')
    assert_requested stub
    assert_equal ['192.0.2.20', MAC, '192.0.2.5'], [record.ip, record.mac, record.options[:nextServer]]
  end

  def test_add_record_resolves_the_next_server
    stub_reservations([])
    Resolv.stubs(:getaddresses).with('tftp.example.com').returns(['2001:db8::5', '192.0.2.5'])
    stub = stub_request(:post, api("#{A}/reservations")).with(body: hash_including('nextServer' => '192.0.2.5'))
                                                        .to_return(json({}, 201))
    add('nextServer' => 'tftp.example.com')
    assert_requested stub
  end

  def local_provider(mode, addresses)
    Proxy::DHCP::Dcdash::Provider.new(client, @catalog, [], Proxy::DHCP::FreeIps.new(60),
                                      next_server: mode, local_addresses: -> { addresses })
  end

  def test_add_record_next_server_local
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations")).with(body: hash_including('nextServer' => '192.0.2.4'))
                                                        .to_return(json({}, 201))
    @provider = local_provider('local', ['127.0.0.1', '198.51.100.4', '192.0.2.4'])
    record = add('nextServer' => '198.51.100.4', 'filename' => 'grub2/shimx64.efi')
    assert_requested stub
    assert_equal '192.0.2.4', record.options[:nextServer]
  end

  def test_add_record_next_server_local_falls_back_to_foreman
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations")).with(body: hash_including('nextServer' => '198.51.100.4'))
                                                        .to_return(json({}, 201))
    @provider = local_provider('local', ['127.0.0.1', '198.51.100.4'])
    add('nextServer' => '198.51.100.4')
    assert_requested stub
  end

  def test_add_record_next_server_none
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations")).with(body: hash_including('nextServer' => ''))
                                                        .to_return(json({}, 201))
    @provider = local_provider('none', [])
    record = add('nextServer' => '198.51.100.4')
    assert_requested stub
    assert_nil record.options[:nextServer]
  end

  HTTP_BOOT = 'http://boot.example.com:8000/httpboot/host-config/aa-bb-cc-dd-ee-ff/grub2/boot.efi'

  def add_http_boot(expected_file)
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations")).with(body: hash_including('bootFileOption' => expected_file))
                                                        .to_return(json({}, 201))
    record = add('nextServer' => '198.51.100.4', 'filename' => HTTP_BOOT)
    assert_requested stub
    assert_equal expected_file, record.options[:filename]
  end

  def test_http_boot_file_gets_the_local_address
    Resolv.stubs(:getaddresses).with('boot.example.com').returns(['2001:db8::4', '198.51.100.4'])
    @provider = local_provider('local', ['127.0.0.1', '198.51.100.4', '192.0.2.4'])
    add_http_boot('http://192.0.2.4:8000/httpboot/host-config/aa-bb-cc-dd-ee-ff/grub2/boot.efi')
  end

  def test_http_boot_file_on_another_server_gets_its_address
    Resolv.stubs(:getaddresses).with('boot.example.com').returns(['203.0.113.8'])
    @provider = local_provider('local', ['127.0.0.1', '198.51.100.4', '192.0.2.4'])
    add_http_boot('http://203.0.113.8:8000/httpboot/host-config/aa-bb-cc-dd-ee-ff/grub2/boot.efi')
  end

  def test_http_boot_file_gets_the_resolved_address_in_foreman_mode
    Resolv.stubs(:getaddresses).with('boot.example.com').returns(['198.51.100.4'])
    @provider = local_provider('foreman', ['198.51.100.4', '192.0.2.4'])
    add_http_boot('http://198.51.100.4:8000/httpboot/host-config/aa-bb-cc-dd-ee-ff/grub2/boot.efi')
  end

  def test_http_boot_file_without_ipv4_address_is_kept
    Resolv.stubs(:getaddresses).with('boot.example.com').returns(['2001:db8::4'])
    @provider = local_provider('foreman', [])
    add_http_boot(HTTP_BOOT)
  end

  def test_boot_file_rewrite_leaves_other_names_alone
    Resolv.expects(:getaddresses).never
    @provider = local_provider('local', ['192.0.2.4'])
    ref = @provider.send(:subnet_ref, '192.0.2.0')
    ['grub2/grubx64.efi', 'https://boot.example.com:8443/httpboot/grub2/boot.efi',
     'http://192.0.2.9:8000/httpboot/grub2/boot.efi', ''].each do |file|
      assert_equal file, @provider.send(:boot_file_for, ref, file)
    end
  end

  def test_next_server_mode_is_checked
    assert_raise(ArgumentError) { local_provider('subnet', []) }
    assert_equal 'foreman', local_provider(nil, []).next_server_mode
  end

  def test_add_record_exists_already
    stub_reservations([reservation('r1', MAC, '192.0.2.20', 'hostname' => 'new.example.com')])
    assert_raise(Proxy::DHCP::AlreadyExists) { add }
    assert_raise(Proxy::DHCP::Collision) { add('filename' => 'pxelinux.0') }
    assert_not_requested :post, api("#{A}/reservations")
  end

  def test_boot_file_option_reads_back_as_the_filename
    url = 'http://192.0.2.4:8000/httpboot/grub2/grubx64.efi'
    stub_reservations([reservation('r1', MAC, '192.0.2.20', 'hostname' => 'new.example.com', 'bootFileOption' => url)])
    assert_equal url, @provider.find_record_by_mac('192.0.2.0', MAC).options[:filename]
    # Foreman's own record, as stored before: no new reservation.
    assert_raise(Proxy::DHCP::AlreadyExists) { add('filename' => url) }
    assert_not_requested :post, api("#{A}/reservations")
  end

  def test_tftp_boot_file_stays_in_the_file_field
    stub_reservations([])
    stub = stub_request(:post, api("#{A}/reservations"))
           .with do |r|
             body = JSON.parse(r.body)
             body['bootFileName'] == 'grub2/grubx64.efi' && !body.key?('bootFileOption')
           end
           .to_return(json({}, 201))
    add('nextServer' => '192.0.2.5', 'filename' => 'grub2/grubx64.efi')
    assert_requested stub
  end

  def test_add_record_collision
    stub_reservations([reservation('r1', 'aa:bb:cc:dd:ee:01', '192.0.2.20')])
    assert_raise(Proxy::DHCP::Collision) { add }
  end

  def test_add_record_related_macs
    stub_reservations([reservation('r1', 'aa:bb:cc:dd:ee:01', '192.0.2.20')])
    stub_request(:post, api("#{A}/reservations")).to_return(json({}, 201))
    add('related_macs' => ['aa:bb:cc:dd:ee:01'])
  end

  def test_add_record_rejected_by_kea
    stub_reservations([])
    stub_request(:post, api("#{A}/reservations")).to_return(error(422, 'rejected', 'duplicate'))
    assert_raise(Proxy::DHCP::Collision) { add }
  end

  def test_add_record_errors
    stub_reservations([])
    assert_raise(Proxy::DHCP::Error) { add('hostname' => nil, 'name' => nil) }
    assert_raise(Proxy::DHCP::Error) { add('<vendor>root' => '/srv') }
    assert_raise_kind_of(Proxy::Validations::Error) { add('ip' => '2001:db8::1') }
    assert_raise(Proxy::DHCP::SubnetNotFound) { add('network' => '10.0.0.0') }
  end

  def test_del_record
    stub_reservations([reservation('r/1', MAC.upcase, '192.0.2.10')])
    stub = stub_request(:delete, api("#{A}/reservations/r%2F1")).with(query: { 'version' => 'vr/1' }).to_return(status: 204)
    record = Proxy::DHCP::Reservation.new('x', '192.0.2.10', MAC, @catalog.find('192.0.2.0').subnet)
    assert_nil @provider.del_record(record)
    assert_requested stub
  end

  def test_del_record_read_only_and_gone
    stub_reservations([reservation('r1', MAC, '192.0.2.10', 'readOnly' => true)])
    subnet = @catalog.find('192.0.2.0').subnet
    assert_raise(Proxy::DHCP::Error) { @provider.del_record(Proxy::DHCP::Reservation.new('x', '192.0.2.10', MAC, subnet)) }
    assert_nil @provider.del_record(Proxy::DHCP::Reservation.new('x', '192.0.2.11', 'aa:bb:cc:dd:ee:99', subnet))
    lease = Proxy::DHCP::Lease.new(nil, '192.0.2.150', MAC, subnet, Time.now, Time.now + 60, 'active')
    assert_nil @provider.del_record(lease)
  end

  # Through the smart proxy's DHCP API, as Foreman calls it.

  def test_api_subnets_and_records
    get '/'
    assert_equal 200, last_response.status
    assert_includes JSON.parse(last_response.body).map { |s| s['network'] }, '192.0.2.0'

    stub_reservations([reservation('r1', MAC, '192.0.2.10', 'hostname' => 'a.example.com')])
    stub_leases([lease('192.0.2.150', 'aa:bb:cc:dd:ee:10')])
    get '/192.0.2.0'
    assert_equal 200, last_response.status, last_response.body
    body = JSON.parse(last_response.body)
    assert_equal(['192.0.2.10'], body['reservations'].map { |r| r['ip'] })
    assert_equal(['192.0.2.150'], body['leases'].map { |r| r['ip'] })

    get '/10.0.0.0'
    assert_equal 404, last_response.status
  end

  def test_api_add_and_delete
    stub_reservations([])
    stub_request(:post, api("#{A}/reservations")).to_return(json({}, 201))
    post '/192.0.2.0', 'hostname' => 'new.example.com', 'ip' => '192.0.2.20', 'mac' => MAC, 'nextServer' => '192.0.2.5',
                       'filename' => 'pxelinux.0'
    assert_equal 200, last_response.status, last_response.body

    stub_reservations([reservation('r1', MAC, '192.0.2.20')])
    stub_request(:delete, api("#{A}/reservations/r1")).with(query: { 'version' => 'vr1' }).to_return(status: 204)
    delete "/192.0.2.0/mac/#{MAC}"
    assert_equal 200, last_response.status, last_response.body
  end
end

class DhcpPluginConfigurationTest < Test::Unit::TestCase
  def test_default_settings
    assert_equal({ :servers => [], :timeout => 30, :subnet_cache_seconds => 60, :blacklist_duration_minutes => 30,
                   :next_server => 'foreman' },
                 Proxy::DHCP::Dcdash::Plugin.default_settings)
  end

  def test_capabilities
    assert_equal %w[dhcp_filename_ipv4 dhcp_filename_hostname], Proxy::DHCP::Dcdash::Plugin.capabilities
  end

  def test_wiring
    container = Proxy::DependencyInjection::Container.new
    settings = { :url => 'https://dcdash.test', :token => 'dcd_x', :servers => ['dhcp4-a'], :subnets => ['192.0.2.0/255.255.255.0'],
                 :subnet_cache_seconds => 10, :blacklist_duration_minutes => 5, :timeout => 30 }
    Proxy::DHCP::Dcdash::PluginConfiguration.new.load_dependency_injection_wirings(container, settings)
    provider = container.get_dependency(:dhcp_provider)
    assert_instance_of Proxy::DHCP::Dcdash::Provider, provider
    assert_equal 300, container.get_dependency(:unused_ips).blacklist_interval
    assert provider.managed_subnet?('192.0.2.0/255.255.255.0')
    assert_false provider.managed_subnet?('198.51.100.0/255.255.255.128')
    assert_same provider.catalog, container.get_dependency(:dhcp_provider).catalog
  end
end
