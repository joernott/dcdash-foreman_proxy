# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

# smart_proxy_dcdash: DNS and DHCP providers for Foreman's smart proxy that use dcdash
# (https://github.com/joernott/dcdash). It registers the providers dns_dcdash and dhcp_dcdash.

module Proxy
  # Dcdash holds what both providers use: the client of dcdash's REST API.
  module Dcdash; end

  module Dns
    # Dcdash is the DNS provider dns_dcdash.
    module Dcdash; end
  end

  module DHCP
    # Dcdash is the DHCP provider dhcp_dcdash.
    module Dcdash; end
  end
end

require 'smart_proxy_dcdash/version'
require 'smart_proxy_dcdash/dns/plugin_configuration'
require 'smart_proxy_dcdash/dns/plugin'
require 'smart_proxy_dcdash/dhcp/plugin_configuration'
require 'smart_proxy_dcdash/dhcp/plugin'
