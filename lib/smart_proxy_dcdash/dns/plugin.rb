# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

module Proxy
  module Dns
    module Dcdash
      # Plugin is the DNS provider dns_dcdash (dns.yml: :use_provider: dns_dcdash; settings in
      # settings.d/dns_dcdash.yml).
      class Plugin < ::Proxy::Provider
        plugin :dns_dcdash, ::Proxy::Dcdash::VERSION

        default_settings :providers => [], :zones => {}, :timeout => 30, :zone_cache_seconds => 300

        requires :dns, '>= 3.0'
        validate :url, url: true
        validate_readable :token_file, :ca_file
        validate_presence :token, if: ->(settings) { settings[:token_file].to_s.empty? }

        load_classes ::Proxy::Dns::Dcdash::PluginConfiguration
        load_dependency_injection_wirings ::Proxy::Dns::Dcdash::PluginConfiguration
      end
    end
  end
end
