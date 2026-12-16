# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require 'ipaddr'
require 'dns_common/dns_common'

module Proxy
  module Dns
    module Dcdash
      # Record is the DNS provider dns_dcdash: it creates and removes records through dcdash,
      # which sends each one to the provider of its zone (Cloudflare, bind9, Active Directory).
      # Conflicts are checked against dcdash's records, not by resolving names, so that caches
      # and split DNS don't matter.
      class Record < ::Proxy::Dns::Record
        include ::Proxy::Log

        # How often a change is tried again when the zone changed in the meantime (dcdash
        # answers 409 conflict: bind9 zones are versioned by their SOA serial).
        ATTEMPTS = 3

        attr_reader :client, :zones, :ttl_seconds

        # ttl: the TTL of new records in seconds; nil or 0 uses the default of the provider.
        def initialize(client, zones, ttl = nil)
          @client = client
          @zones = zones
          super(client.url.host, ttl.to_i.positive? ? ttl.to_i : nil)
          @ttl_seconds = ttl.to_i
        end

        # The conflict checks return -1 (no record), 0 (the same record exists) or 1 (another
        # record exists), as those of Proxy::Dns::Record.

        def a_record_conflicts(fqdn, ip)
          address_conflicts(fqdn, 'A', ip)
        end

        def aaaa_record_conflicts(fqdn, ip)
          address_conflicts(fqdn, 'AAAA', ip)
        end

        def cname_record_conflicts(fqdn, target)
          name_conflicts(fqdn, 'CNAME', target)
        end

        def ptr_record_conflicts(content, name)
          name_conflicts(name, 'PTR', content)
        end

        def do_create(name, value, type)
          provider, zone = zones.find(name)
          body = { 'name' => fqdn(name), 'type' => type, 'content' => content(type, value), 'ttl' => @ttl_seconds }
          with_retries("create #{type} #{name}") do
            body['version'] = records(provider, zone, name, type)['version'].to_s
            client.post(records_path(provider, zone), body)
          end
          logger.info("dcdash: created #{type} #{fqdn(name)} -> #{body['content']} in #{provider}/#{zone}")
          true
        rescue Proxy::Dcdash::Error => e
          raise ::Proxy::Dns::Collision, "#{name} #{type} already exists" if e.code == 'exists'

          raise ::Proxy::Dns::Error, e.message
        end

        def do_remove(name, type)
          provider, zone = zones.find(name)
          removed = 0
          with_retries("remove #{type} #{name}") do
            matching(provider, zone, name, type).each do |record|
              client.delete("#{records_path(provider, zone)}/#{Proxy::Dcdash::Client.escape(record['id'])}",
                            'version' => record['version'])
              removed += 1
            end
          end
          raise ::Proxy::Dns::NotFound, "Cannot find DNS entry for #{name} #{type}" if removed.zero?

          logger.info("dcdash: removed #{removed} #{type} record(s) of #{fqdn(name)} in #{provider}/#{zone}")
          true
        rescue Proxy::Dcdash::Error => e
          raise ::Proxy::Dns::Error, e.message
        end

        private

        def fqdn(name)
          name.to_s.downcase.chomp('.')
        end

        # content returns a value in the format of dcdash (zone-file presentation): names end
        # with a dot, because dcdash appends the zone to names without one.
        def content(type, value)
          case type
          when 'CNAME', 'PTR', 'NS'
            "#{fqdn(value)}."
          when 'SRV'
            parts = value.to_s.split
            parts[-1] = "#{fqdn(parts[-1])}." unless parts.empty?
            parts.join(' ')
          else
            value.to_s
          end
        end

        def records_path(provider, zone)
          "/api/v1/dns/providers/#{Proxy::Dcdash::Client.escape(provider)}/zones/#{Proxy::Dcdash::Client.escape(zone)}/records"
        end

        def records(provider, zone, name, type)
          client.get(records_path(provider, zone), 'name' => fqdn(name), 'type' => type)
        end

        def matching(provider, zone, name, type)
          records(provider, zone, name, type)['records'].select do |r|
            fqdn(r['name']) == fqdn(name) && r['type'].casecmp?(type) && !r['readOnly']
          end
        end

        def lookup(name, type)
          provider, zone = zones.find(name)
          matching(provider, zone, name, type)
        rescue Proxy::Dcdash::Error => e
          raise ::Proxy::Dns::Error, e.message
        end

        def address_conflicts(fqdn, type, ip)
          begin
            wanted = IPAddr.new(ip)
          rescue IPAddr::Error
            raise ::Proxy::Dns::Error, "Not an IP Address: '#{ip}'"
          end
          found = lookup(fqdn, type)
          return -1 if found.empty?
          return 0 if found.any? { |r| (IPAddr.new(r['content']) rescue nil) == wanted }

          1
        end

        def name_conflicts(name, type, target)
          found = lookup(name, type)
          return -1 if found.empty?
          return 0 if found.any? { |r| fqdn(r['content']) == fqdn(target) }

          1
        end

        # with_retries runs the block again when the zone changed in the meantime.
        def with_retries(what)
          attempt = 0
          begin
            attempt += 1
            yield
          rescue Proxy::Dcdash::Error => e
            raise unless e.code == 'conflict' && attempt < ATTEMPTS

            logger.debug("dcdash: #{what}: the zone changed, trying again")
            retry
          end
        end
      end
    end
  end
end
