# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require 'ipaddr'
require 'resolv'
require 'socket'
require 'time'
require 'dhcp_common/server'

module Proxy
  module DHCP
    module Dcdash
      # Provider is the DHCP provider dhcp_dcdash: it reads subnets, reservations and leases
      # of Kea servers through dcdash and creates and deletes host reservations there.
      # Reservations are identified by their MAC address (hw-address), as Foreman does.
      class Provider < ::Proxy::DHCP::Server
        include ::Proxy::Log

        # Kea's lease states as the smart proxy names them (ISC dhcpd's binding states).
        LEASE_STATES = { 'assigned' => 'active', 'declined' => 'abandoned', 'expired' => 'free',
                         'released' => 'free' }.freeze

        # NEXT_SERVER_MODES are the values of the setting :next_server.
        NEXT_SERVER_MODES = %w[foreman local none].freeze

        # HTTP_BOOT_URL matches an HTTP boot file name: scheme, host, optional port and path.
        HTTP_BOOT_URL = %r{\A(http://)([^/:\[\]]+)(:\d+)?(/.*)?\z}i.freeze

        # URL_BOOT_FILE matches a boot file that is a URL (UEFI HTTP boot).
        URL_BOOT_FILE = %r{\Ahttps?://}i.freeze

        attr_reader :client, :catalog, :next_server_mode

        # next_server: "foreman" stores Foreman's next server, "local" the smart proxy's own
        # address in the host's subnet (Foreman's if it has none there), "none" no next server
        # (Kea's default applies). local_addresses returns this host's IPv4 addresses (tests).
        def initialize(client, catalog, managed_subnets, free_ips, next_server: 'foreman',
                       local_addresses: -> { Socket.ip_address_list.select(&:ipv4?).map(&:ip_address) })
          @client = client
          @catalog = catalog
          @next_server_mode = next_server.to_s.empty? ? 'foreman' : next_server.to_s
          unless NEXT_SERVER_MODES.include?(@next_server_mode)
            raise ArgumentError, "dcdash: next_server must be one of #{NEXT_SERVER_MODES.join(', ')}, not #{next_server}"
          end

          @local_addresses = local_addresses
          super('dcdash', managed_subnets, nil, free_ips)
        end

        def subnets
          catalog.all.values.map(&:subnet).select { |s| managed?(s) }
        end

        def find_subnet(address)
          ref = catalog.find(address)
          ref && managed?(ref.subnet) ? ref.subnet : nil
        end

        def get_subnet(address)
          find_subnet(address) || raise(::Proxy::DHCP::SubnetNotFound, "No such subnet: #{address}")
        end

        def all_hosts(network)
          ref = subnet_ref(network)
          reservations(ref).filter_map { |r| reservation_record(ref, r) }
        end

        def all_leases(network)
          ref = subnet_ref(network)
          data = client.get(server_path(ref, 'leases'), 'subnet' => ref.id)
          logger.warn("dcdash: subnet #{ref.prefix} has more leases than dcdash returns") if data['truncated']
          data['leases'].filter_map { |l| lease_record(ref, l) }
        rescue Proxy::Dcdash::Error => e
          raise ::Proxy::DHCP::Error, e.message
        end

        def find_records_by_ip(network, ip)
          ref = subnet_ref(network)
          hosts = all_hosts(network).select { |r| r.ip == ip }
          return hosts unless hosts.empty?

          search_leases(ref, 'ip', ip).select { |l| l.ip == ip }.first(1)
        end

        def find_record_by_mac(network, mac)
          ref = subnet_ref(network)
          mac = mac.to_s.downcase
          all_hosts(network).find { |r| r.mac == mac } ||
            search_leases(ref, 'hw-address', mac).find { |l| l.mac == mac }
        end

        def find_ip_by_mac_address_and_range(subnet, mac, from_address, to_address)
          r = find_record_by_mac(subnet.network, mac)
          return nil unless r && (IPAddr.new(from_address)..IPAddr.new(to_address)).cover?(IPAddr.new(r.ip))

          logger.debug("dcdash: found the DHCP record #{r}, reusing its address")
          r.ip
        end

        # find_similar_records returns the reservations with the address or the MAC address.
        def find_similar_records(network, ip, mac)
          mac = mac.to_s.downcase
          all_hosts(network).select { |r| r.ip == ip || r.mac == mac }
        end

        def add_record(options = {})
          related_macs = options.delete('related_macs') || []
          name, ip, mac, network, opts = clean_up_add_record_parameters(options)
          mac = validate_mac(mac)
          validate_ip(ip, 4)
          raise ::Proxy::DHCP::Error, 'Must provide hostname' unless name
          raise ::Proxy::DHCP::Error, 'DHCP implementation does not support Vendor Options' if vendor_options_included?(opts)

          ref = subnet_ref(network)
          hostname = (opts[:hostname] || name).to_s.downcase.chomp('.')
          next_server = next_server_for(ref, opts[:nextServer])
          filename = boot_file_for(ref, opts[:filename].to_s)
          wanted = { :hostname => hostname, :nextServer => next_server, :filename => filename }

          similar = find_similar_records(network, ip, mac).reject { |r| related_macs.include?(r.mac) }
          if similar.size == 1 && similar.first.ip == ip && similar.first.mac == mac && same?(similar.first, wanted)
            logger.debug("dcdash: the DHCP reservation #{similar.first} exists already")
            raise ::Proxy::DHCP::AlreadyExists
          end
          raise ::Proxy::DHCP::Collision, "Record #{network}/#{ip} already exists" unless similar.empty?

          body = { 'subnetId' => ref.id, 'identifierType' => 'hw-address', 'identifier' => mac,
                   'ipAddresses' => [ip], 'hostname' => hostname, 'nextServer' => next_server }
          client.post(server_path(ref, 'reservations'), body.merge(boot_file_field(filename)))
          logger.info("dcdash: added the DHCP reservation #{hostname} (#{ip} / #{mac}) on #{ref.server}, " \
                      "next server #{next_server.empty? ? '-' : next_server}, boot file #{filename.empty? ? '-' : filename}")
          ::Proxy::DHCP::Reservation.new(name, ip, mac, ref.subnet, record_options(hostname, next_server, filename))
        rescue Proxy::Dcdash::Error => e
          # Kea refuses a reservation for an address or MAC address that is reserved already.
          raise ::Proxy::DHCP::Collision, e.message if e.code == 'rejected'

          raise ::Proxy::DHCP::Error, e.message
        end

        def del_record(record)
          if record.is_a?(::Proxy::DHCP::Lease)
            logger.debug("dcdash: #{record} is a lease, not deleting it")
            return nil
          end

          ref = subnet_ref(record.subnet_address)
          found = reservations(ref).find do |r|
            r['identifierType'] == 'hw-address' && r['identifier'].to_s.casecmp?(record.mac)
          end
          return nil if found.nil?
          raise ::Proxy::DHCP::Error, "The reservation #{record} is in Kea's configuration file and can't be deleted" if found['readOnly']

          client.delete("#{server_path(ref, 'reservations')}/#{Proxy::Dcdash::Client.escape(found['id'])}",
                        'version' => found['version'])
          logger.info("dcdash: deleted the DHCP reservation #{record} on #{ref.server}")
          nil
        rescue Proxy::Dcdash::Error => e
          return nil if e.not_found?

          raise ::Proxy::DHCP::Error, e.message
        end

        private

        def subnet_ref(network)
          ref = catalog.find(network)
          raise ::Proxy::DHCP::SubnetNotFound, "No such subnet: #{network}" if ref.nil? || !managed?(ref.subnet)

          ref
        end

        # managed? tells whether the setting subnets (network/netmask) allows a subnet.
        def managed?(subnet)
          managed_subnet?("#{subnet.network}/#{subnet.netmask}")
        end

        def server_path(ref, what)
          "/api/v1/dhcp/servers/#{Proxy::Dcdash::Client.escape(ref.server)}/#{what}"
        end

        def reservations(ref)
          client.get(server_path(ref, 'reservations'), 'subnet' => ref.id)['reservations']
        rescue Proxy::Dcdash::Error => e
          raise ::Proxy::DHCP::Error, e.message
        end

        def search_leases(ref, key, value)
          client.get(server_path(ref, 'leases'), 'by' => key, 'q' => value)['leases'].filter_map do |l|
            l['subnetId'] == ref.id ? lease_record(ref, l) : nil
          end
        rescue Proxy::Dcdash::Error => e
          logger.debug("dcdash: lease search #{key}=#{value} on #{ref.server}: #{e.message}")
          []
        end

        def record_options(hostname, next_server, filename)
          opts = { :hostname => hostname }
          opts[:nextServer] = next_server unless next_server.to_s.empty?
          opts[:filename] = filename unless filename.to_s.empty?
          opts
        end

        def same?(record, wanted)
          record.options[:hostname].to_s.casecmp?(wanted[:hostname]) &&
            record.options[:nextServer].to_s == wanted[:nextServer].to_s &&
            record.options[:filename].to_s == wanted[:filename].to_s
        end

        # reservation_record converts a dcdash reservation; those without a MAC address or an
        # IPv4 address aren't host reservations Foreman knows.
        def reservation_record(ref, r)
          return nil unless r['identifierType'] == 'hw-address'

          ip = Array(r['ipAddresses']).find { |a| valid_ip4?(a) }
          return nil if ip.nil?

          hostname = r['hostname'].to_s
          file = r['bootFileName'].to_s.empty? ? r['bootFileOption'] : r['bootFileName']
          opts = record_options(hostname, r['nextServer'], file)
          opts.delete(:hostname) if hostname.empty?
          opts[:deleteable] = !r['readOnly']
          ::Proxy::DHCP::Reservation.new(hostname.empty? ? ip : hostname, ip, r['identifier'].to_s.downcase, ref.subnet, opts)
        rescue ::Proxy::Validations::Error => e
          logger.debug("dcdash: ignoring the reservation #{r['identifier']}: #{e.message}")
          nil
        end

        def lease_record(ref, l)
          return nil if l['hwAddress'].to_s.empty? || !valid_ip4?(l['ipAddress'].to_s)

          ends = Time.parse(l['expires'])
          starts = ends - l['validLifetime'].to_i
          opts = l['hostname'].to_s.empty? ? {} : { :hostname => l['hostname'] }
          ::Proxy::DHCP::Lease.new(l['hostname'], l['ipAddress'], l['hwAddress'].downcase, ref.subnet, starts, ends,
                                   LEASE_STATES.fetch(l['state'], l['state']), opts)
        rescue ::Proxy::Validations::Error, ArgumentError => e
          logger.debug("dcdash: ignoring the lease of #{l['ipAddress']}: #{e.message}")
          nil
        end

        # next_server_for returns the next server to store for a reservation in ref's subnet,
        # following the setting :next_server.
        def next_server_for(ref, value)
          case next_server_mode
          when 'none' then ''
          when 'local'
            local = local_address(ref)
            logger.warn("dcdash: no own address in #{ref.prefix}, using Foreman's next server #{value}") if local.nil?
            local || next_server_address(value)
          else next_server_address(value)
          end
        end

        # local_address returns the smart proxy's own IPv4 address in ref's subnet, or nil.
        def local_address(ref)
          @local_addresses.call.find { |a| ref.subnet.include?(a) }
        rescue SocketError, SystemCallError => e
          logger.warn("dcdash: cannot list the local addresses: #{e.message}")
          nil
        end

        # boot_file_field returns the dcdash field for a boot file: a URL goes into option 67
        # (bootFileOption, dcdash 0.12.1), which UEFI firmware prefers to the file field, because
        # the Debian installer loads a URL in the file field as its preseed file. Other names
        # stay in the file field (bootFileName).
        def boot_file_field(filename)
          URL_BOOT_FILE.match?(filename) ? { 'bootFileOption' => filename } : { 'bootFileName' => filename }
        end

        # boot_file_for returns the boot file name to store for a reservation in ref's subnet.
        # UEFI HTTP boot clients (the firmware and GRUB's UEFI HTTP driver) often can't resolve
        # host names, so the host of an http:// URL becomes an IPv4 address: the smart proxy's
        # own address in the subnet if the name points to this smart proxy and the setting
        # :next_server is "local", else the name's address. https:// URLs keep their name for
        # the certificate check; a name without an IPv4 address stays as it is.
        def boot_file_for(ref, filename)
          m = HTTP_BOOT_URL.match(filename)
          return filename if m.nil? || valid_ip4?(m[2])

          addresses = Resolv.getaddresses(m[2]).select { |a| valid_ip4?(a) }
          address = local_boot_address(ref, addresses) || addresses.first
          if address.nil?
            logger.warn("dcdash: the boot server #{m[2]} has no IPv4 address, keeping the boot file #{filename}")
            return filename
          end

          "#{m[1]}#{address}#{m[3]}#{m[4]}"
        end

        # local_boot_address returns the smart proxy's own address in ref's subnet if the setting
        # :next_server is "local" and one of addresses belongs to this smart proxy.
        def local_boot_address(ref, addresses)
          return nil unless next_server_mode == 'local'

          own = @local_addresses.call
          return nil if (own & addresses).empty?

          local_address(ref)
        rescue SocketError, SystemCallError => e
          logger.warn("dcdash: cannot list the local addresses: #{e.message}")
          nil
        end

        # next_server_address returns the IPv4 address of Foreman's next server, which can be a
        # host name (the TFTP server name of the smart proxy).
        def next_server_address(value)
          value = value.to_s.strip
          return value if value.empty? || valid_ip4?(value)

          Resolv.getaddresses(value).find { |a| valid_ip4?(a) } ||
            raise(::Proxy::DHCP::Error, "The next server #{value} has no IPv4 address")
        end
      end
    end
  end
end
