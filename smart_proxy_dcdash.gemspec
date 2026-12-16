# frozen_string_literal: true

# SPDX-License-Identifier: GPL-3.0-or-later

require File.expand_path('lib/smart_proxy_dcdash/version', __dir__)

Gem::Specification.new do |s|
  s.name        = 'smart_proxy_dcdash'
  s.version     = Proxy::Dcdash::VERSION
  s.license     = 'GPL-3.0-or-later'
  s.authors     = ['Jörn Ott']
  s.homepage    = 'https://github.com/joernott/dcdash-foreman_proxy'
  s.summary     = 'DNS and DHCP providers for the Foreman smart proxy that use dcdash'
  s.description = 'dns_dcdash and dhcp_dcdash manage DNS records (Cloudflare, bind9, Active Directory) ' \
                  'and Kea host reservations through the REST API of dcdash, so one smart proxy can ' \
                  'use every DNS and DHCP server dcdash manages.'

  s.files            = Dir['{config,lib,bundler.d}/**/*'] + ['README.md', 'LICENSE', 'CHANGELOG.md']
  s.extra_rdoc_files = ['README.md', 'LICENSE']
  s.require_paths    = ['lib']

  s.required_ruby_version = '>= 2.7'
  s.metadata['rubygems_mfa_required'] = 'true'
end
