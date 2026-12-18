# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the gem uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.2] - 2026-12-18

### Fixed

- dhcp_dcdash: a boot file URL (UEFI HTTP boot) is stored as DHCP option 67 instead of the
  `file` field. The Debian installer loads a URL in the `file` field as its preseed file and
  stopped with "the preconfiguration file may be corrupt"; UEFI firmware prefers option 67.
  Needs dcdash 0.12.1 for URL boot files; TFTP file names work with dcdash 0.12.0 as before.

## [0.1.1] - 2026-12-18

### Fixed

- dhcp_dcdash reports the capabilities `dhcp_filename_ipv4` and `dhcp_filename_hostname`, like
  the ISC provider. Foreman no longer warns "DHCP proxy does not report dhcp_filename_ipv4 or
  dhcp_filename_hostname capability" when it passes a host name as boot server (HTTP boot).
- dhcp_dcdash: HTTP boot loaded GRUB, but GRUB couldn't fetch its configuration: the boot file
  URL named the HTTP boot server by host name, which GRUB's UEFI HTTP driver rejects
  (`EFI_INVALID_PARAMETER`). The host of an `http://` boot file URL is now an IPv4 address;
  with `:next_server: local` the smart proxy's own address in the host's subnet.
- README: the `:next_server` row was at the top of the file instead of in the DHCP settings
  table.

## [0.1.0] - 2026-12-17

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
