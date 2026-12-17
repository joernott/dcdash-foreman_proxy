# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the gem uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - unreleased

### Added

- dns_dcdash: create and remove A, AAAA, CNAME, PTR and SRV records through dcdash, in any
  zone of any dcdash DNS provider (Cloudflare, bind9, Active Directory).
- dhcp_dcdash: subnets, reservations and leases of Kea servers through dcdash; create and
  delete host reservations with next-server and boot file name.
- dhcp_dcdash: the setting `:next_server` (`foreman`, `local`, `none`) chooses the next server
  of new reservations; `local` uses the smart proxy's own address in the host's subnet.
- Needs dcdash 0.12 (API tokens for the REST API).
- Packages: a `.deb` (`ruby-smart-proxy-dcdash`) and an `.rpm` (`rubygem-smart_proxy_dcdash`)
  that install the gem for the system Ruby, the `bundler.d` file of the smart proxy and the
  example settings. Releases attach them and the gem, and push the gem to rubygems.org.
