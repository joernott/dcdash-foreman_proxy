# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

module Proxy
  module DHCP
    module Dcdash
      # Plugin is the DHCP provider dhcp_dcdash (dhcp.yml: :use_provider: dhcp_dcdash; settings
      # in settings.d/dhcp_dcdash.yml).
      class Plugin < ::Proxy::Provider
        plugin :dhcp_dcdash, ::Proxy::Dcdash::VERSION

        # Foreman may pass a host name as next server (like the ISC provider, the provider
        # resolves it to an IPv4 address) and a URL with a host name as boot file (HTTP boot).
        capability 'dhcp_filename_ipv4'
        capability 'dhcp_filename_hostname'

        default_settings :servers => [], :timeout => 30, :subnet_cache_seconds => 60,
                         :blacklist_duration_minutes => 30, :next_server => 'foreman'

        requires :dhcp, '>= 3.0'
        validate :url, url: true
        validate_readable :token_file, :ca_file
        validate_presence :token, if: ->(settings) { settings[:token_file].to_s.empty? }

        load_classes ::Proxy::DHCP::Dcdash::PluginConfiguration
        load_dependency_injection_wirings ::Proxy::DHCP::Dcdash::PluginConfiguration

        start_services :unused_ips
      end
    end
  end
end
