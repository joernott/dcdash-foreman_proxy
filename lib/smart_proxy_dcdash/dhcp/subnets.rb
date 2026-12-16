# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require 'ipaddr'
require 'monitor'
require 'dhcp_common/subnet'

module Proxy
  module DHCP
    module Dcdash
      # SubnetRef is a subnet of a dcdash DHCP server: the server's name, Kea's subnet ID,
      # the prefix and the subnet as the smart proxy sees it.
      SubnetRef = Struct.new(:server, :id, :prefix, :subnet) do
        def network
          subnet.network
        end
      end

      # Subnets is the catalog of the DHCPv4 subnets of the dcdash servers, cached. Each
      # subnet belongs to the first server that has it: the servers of a Kea HA pair have the
      # same subnets, and dcdash writes reservations to the partner with the host database.
      class Subnets
        include ::Proxy::Log

        attr_reader :client

        # servers: names of the dcdash DHCP servers to use, in order of preference; empty: all
        # DHCPv4 servers, one of each HA group.
        def initialize(client, servers: [], cache_seconds: 60)
          @client = client
          @servers = Array(servers).map(&:to_s)
          @cache_seconds = cache_seconds.to_i
          @monitor = Monitor.new
          @refs = nil
          @loaded_at = nil
        end

        # all returns the SubnetRefs by network address ("192.0.2.0").
        def all
          @monitor.synchronize do
            if @refs.nil? || Time.now - @loaded_at > @cache_seconds
              @refs = load
              @loaded_at = Time.now
            end
            @refs
          end
        end

        # find returns the SubnetRef of a network address, or of the subnet that contains an
        # address; nil if there is none.
        def find(address)
          refs = all
          return refs[address.to_s] if refs.key?(address.to_s)

          ip = IPAddr.new(address.to_s)
          refs.values.find { |r| r.subnet.include?(ip) }
        rescue IPAddr::Error
          nil
        end

        def reload
          @monitor.synchronize { @refs = nil }
        end

        private

        def load
          refs = {}
          names = servers
          names.each do |name|
            client.get("/api/v1/dhcp/servers/#{Proxy::Dcdash::Client.escape(name)}/subnets")['subnets'].each do |sn|
              ref = subnet_ref(name, sn)
              refs[ref.network] ||= ref if ref
            end
          rescue Proxy::Dcdash::Error => e
            # An unavailable server doesn't hide the subnets of the others (its HA partner).
            logger.warn("dcdash: cannot list the subnets of #{name}: #{e.message}")
          end
          logger.debug("dcdash: #{refs.size} DHCP subnets in #{names.join(', ')}")
          refs
        end

        def servers
          list = client.get('/api/v1/dhcp/servers')['servers'].select { |s| s['family'] == 'v4' }
          unless @servers.empty?
            return @servers.select { |name| list.any? { |s| s['name'] == name } }.tap do |found|
              missing = @servers - found
              logger.warn("dcdash: no DHCPv4 server #{missing.join(', ')} (or the API token's role may not read it)") unless missing.empty?
            end
          end

          groups = []
          list.each_with_object([]) do |s, names|
            group = s['haGroup'].to_s
            next if !group.empty? && groups.include?(group)

            groups << group unless group.empty?
            names << s['name']
          end
        end

        def subnet_ref(server, sn)
          network, length = sn['prefix'].to_s.split('/')
          addr = IPAddr.new(network)
          return nil unless addr.ipv4? && length

          netmask = IPAddr.new('255.255.255.255').mask(length.to_i).to_s
          SubnetRef.new(server, sn['id'], sn['prefix'], build_subnet(network, netmask, sn))
        rescue IPAddr::Error, ::Proxy::Validations::Error => e
          logger.warn("dcdash: ignoring the subnet #{sn['prefix']} of #{server}: #{e.message}")
          nil
        end

        def build_subnet(network, netmask, sn)
          options = subnet_options(sn['options'] || [])
          range = pool_range(sn['pools'] || [])
          begin
            ::Proxy::DHCP::Subnet.new(network, netmask, range ? options.merge(:range => range) : options)
          rescue ::Proxy::DHCP::Error, ::Proxy::Validations::Error => e
            logger.debug("dcdash: subnet #{network}: #{e.message}; without the pool range")
            ::Proxy::DHCP::Subnet.new(network, netmask, options)
          end
        end

        def list(data)
          data.to_s.split(',').map(&:strip).reject(&:empty?)
        end

        # subnet_options maps Kea's option data to the options of Proxy::DHCP::Subnet.
        def subnet_options(option_data)
          option_data.each_with_object({}) do |o, opts|
            case o['name']
            when 'routers' then opts[:routers] = list(o['data'])
            when 'domain-name-servers' then opts[:domain_name_servers] = list(o['data'])
            when 'domain-name' then opts[:domain_name] = o['data'].to_s.delete('"')
            when 'ntp-servers' then opts[:ntp_servers] = list(o['data'])
            when 'interface-mtu' then opts[:interface_mtu] = [o['data'].to_i]
            end
          end
        end

        # pool_range returns the first address pool ("first - last") as [first, last].
        def pool_range(pools)
          pools.each do |pool|
            first, last = pool.to_s.split('-').map(&:strip)
            next if first.nil? || last.nil? || pool.include?('/')

            return [first, last]
          end
          nil
        end
      end
    end
  end
end
