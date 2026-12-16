# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require 'monitor'

module Proxy
  module Dns
    module Dcdash
      # Zones finds the dcdash DNS provider and zone of a name: the zone with the longest
      # matching suffix among the zones the token's role may read. The zone list is cached.
      class Zones
        include ::Proxy::Log

        attr_reader :client

        # providers: names of the dcdash providers to use, in order of preference (empty: all).
        # pinned: zone name => provider name, for zones that several providers have.
        def initialize(client, providers: [], pinned: {}, cache_seconds: 300)
          @client = client
          @providers = Array(providers).map(&:to_s)
          @pinned = (pinned || {}).to_h { |zone, provider| [normalize(zone), provider.to_s] }
          @cache_seconds = cache_seconds.to_i
          @monitor = Monitor.new
          @zones = nil
          @loaded_at = nil
        end

        # find returns [provider, zone] for a fully qualified name, or raises
        # Proxy::Dns::Error if no readable zone contains it.
        def find(name)
          name = normalize(name)
          labels = name.split('.')
          labels.each_index do |i|
            zone = labels[i..].join('.')
            providers = zones[zone]
            return [choose(zone, providers), zone] if providers
          end
          raise ::Proxy::Dns::Error, "dcdash: no zone for #{name} (or the API token's role may not read it)"
        end

        # reload forgets the cached zones, e.g. after a zone was created in dcdash.
        def reload
          @monitor.synchronize { @zones = nil }
        end

        # zones returns zone name => provider names, in the order of preference.
        def zones
          @monitor.synchronize do
            if @zones.nil? || Time.now - @loaded_at > @cache_seconds
              @zones = load
              @loaded_at = Time.now
            end
            @zones
          end
        end

        private

        def normalize(name)
          name.to_s.downcase.chomp('.')
        end

        def choose(zone, providers)
          pinned = @pinned[zone]
          if pinned
            return pinned if providers.include?(pinned)

            raise ::Proxy::Dns::Error, "dcdash: zone #{zone} is pinned to #{pinned}, which doesn't have it"
          end
          if providers.size > 1
            logger.warn("dcdash: zone #{zone} is in #{providers.join(', ')}; using #{providers.first} (pin it with :zones)")
          end
          providers.first
        end

        def load
          names = client.get('/api/v1/dns/providers')['providers'].map { |p| p['name'] }
          names = @providers.select { |p| names.include?(p) } unless @providers.empty?
          found = {}
          names.each do |provider|
            zones_of(provider).each { |zone| (found[normalize(zone)] ||= []) << provider }
          end
          logger.debug("dcdash: #{found.size} DNS zones in #{names.join(', ')}")
          found
        end

        def zones_of(provider)
          client.get("/api/v1/dns/providers/#{Proxy::Dcdash::Client.escape(provider)}/zones")['zones'].map { |z| z['name'] }
        rescue Proxy::Dcdash::Error => e
          # A provider that fails (e.g. a bind9 server that can't be reached) doesn't hide the
          # zones of the others.
          logger.warn("dcdash: cannot list the zones of #{provider}: #{e.message}")
          []
        end
      end
    end
  end
end
