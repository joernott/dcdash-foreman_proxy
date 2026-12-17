# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

module Proxy
  module DHCP
    module Dcdash
      # PluginConfiguration loads the classes of dhcp_dcdash and wires them.
      class PluginConfiguration
        def load_classes
          require 'dhcp_common/dhcp_common'
          require 'dhcp_common/free_ips'
          require 'smart_proxy_dcdash/client'
          require 'smart_proxy_dcdash/dhcp/subnets'
          require 'smart_proxy_dcdash/dhcp/provider'
        end

        def load_dependency_injection_wirings(container, settings)
          container.singleton_dependency :dcdash_client, -> { ::Proxy::Dcdash::Client.new(settings) }
          container.singleton_dependency :dcdash_subnets, (lambda do
            ::Proxy::DHCP::Dcdash::Subnets.new(container.get_dependency(:dcdash_client),
                                               servers: settings[:servers],
                                               cache_seconds: settings[:subnet_cache_seconds])
          end)
          container.singleton_dependency :unused_ips,
                                         -> { ::Proxy::DHCP::FreeIps.new(settings[:blacklist_duration_minutes].to_i * 60) }
          container.dependency :dhcp_provider, (lambda do
            ::Proxy::DHCP::Dcdash::Provider.new(container.get_dependency(:dcdash_client),
                                                container.get_dependency(:dcdash_subnets),
                                                settings[:subnets],
                                                container.get_dependency(:unused_ips),
                                                next_server: settings[:next_server])
          end)
        end
      end
    end
  end
end
