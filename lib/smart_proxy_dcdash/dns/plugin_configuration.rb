# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

module Proxy
  module Dns
    module Dcdash
      # PluginConfiguration loads the classes of dns_dcdash and wires them.
      class PluginConfiguration
        def load_classes
          require 'dns_common/dns_common'
          require 'smart_proxy_dcdash/client'
          require 'smart_proxy_dcdash/dns/zones'
          require 'smart_proxy_dcdash/dns/record'
        end

        def load_dependency_injection_wirings(container, settings)
          container.singleton_dependency :dcdash_client, -> { ::Proxy::Dcdash::Client.new(settings) }
          container.singleton_dependency :dcdash_zones, (lambda do
            ::Proxy::Dns::Dcdash::Zones.new(container.get_dependency(:dcdash_client),
                                            providers: settings[:providers],
                                            pinned: settings[:zones],
                                            cache_seconds: settings[:zone_cache_seconds])
          end)
          container.dependency :dns_provider, (lambda do
            ::Proxy::Dns::Dcdash::Record.new(container.get_dependency(:dcdash_client),
                                             container.get_dependency(:dcdash_zones),
                                             ttl(settings))
          end)
        end

        # ttl returns the TTL of new records: the setting ttl if it is set (0: the default of the
        # dcdash DNS provider), otherwise dns_ttl of dns.yml, as with the other DNS providers.
        def ttl(settings)
          settings[:ttl].nil? ? settings[:dns_ttl] : settings[:ttl]
        end
      end
    end
  end
end
