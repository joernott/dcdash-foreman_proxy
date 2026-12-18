# smart_proxy_dcdash

DNS and DHCP providers for [Foreman's smart proxy](https://github.com/theforeman/smart-proxy) that
use [dcdash](https://github.com/joernott/dcdash) instead of talking to a DNS or DHCP server
directly.

- **dns_dcdash** creates and removes DNS records in any zone that dcdash manages. Each record
  goes to the DNS provider of its zone, so one smart proxy can, for example, write the forward
  zone to Cloudflare and the reverse zones to a bind9 server.
- **dhcp_dcdash** reads subnets, reservations and leases of the Kea servers in dcdash and
  creates and deletes host reservations, with the boot options next-server and file name for
  PXE. It can use subnets of several Kea servers.

Every change goes through dcdash's REST API. That means dcdash's permission checks and its
audit log apply to them, the same as to changes made in the dcdash UI.

## Requirements

- Smart proxy 3.0 or newer. Tested against smart-proxy 5.0 and the `develop` branch.
- Ruby 2.7 or newer. The gem only uses the Ruby standard library.
- dcdash 0.12 or newer, which adds API tokens for the REST API, the record filters and the
  boot fields of reservations.

## Installation

Each release on GitHub has a `.deb` and an `.rpm` package and the gem attached; the gem is
also on [rubygems.org](https://rubygems.org/gems/smart_proxy_dcdash). Use one of them and
restart the smart proxy afterwards.

**Packages** (Foreman's packaged smart proxy on Debian/Ubuntu or EL). They install the gem
where the system Ruby finds it, `bundler.d/dcdash.rb` into
`/usr/share/foreman-proxy/bundler.d/` and the example settings as
`/etc/foreman-proxy/settings.d/*_dcdash.yml.example`:

```sh
# Debian, Ubuntu
curl -LO https://github.com/joernott/dcdash-foreman_proxy/releases/download/v0.1.0/ruby-smart-proxy-dcdash_0.1.0_all.deb
apt install ./ruby-smart-proxy-dcdash_0.1.0_all.deb
# EL
dnf install https://github.com/joernott/dcdash-foreman_proxy/releases/download/v0.1.0/rubygem-smart_proxy_dcdash-0.1.0-1.noarch.rpm
```

**Gem**: install it into the Ruby that the smart proxy runs with, then copy
[bundler.d/dcdash.rb](bundler.d/dcdash.rb) to the smart proxy's `bundler.d` directory (for
example `/usr/share/foreman-proxy/bundler.d/`):

```sh
gem install smart_proxy_dcdash
```

Don't combine both: remove a gem installed with `gem install` before installing a package.

To build the gem and the packages yourself, run `scripts/packages.sh` (it needs Ruby, and nfpm
or docker/podman); the files are in `pkg/`.

## Setting up dcdash

1. Create a role for the smart proxy. It may only write the zones and subnets that Foreman
   manages:

   ```yaml
   roles:
     - name: foreman-proxy
       groups: []
       permissions:
         - "dns:*:example.com:write"       # forward zones of the hosts
         - "dns:*:*.in-addr.arpa:write"    # reverse zones
         - "dhcp:dhcp4-a:10.15.*:write"    # subnets of the hosts
   ```

   The DNS provider has to see every zone it writes to, and the DHCP provider every subnet.
   The `write` permission includes `read`.

2. Create an API token that may use the REST API:

   ```sh
   sudo -u dcdash dcdash token create foreman-proxy --role foreman-proxy --api --days 366
   ```

   Store the token on the smart proxy, readable only by the smart proxy:

   ```sh
   install -m 0640 -o root -g foreman-proxy /dev/null /etc/foreman-proxy/dcdash.token
   echo 'dcd_…' > /etc/foreman-proxy/dcdash.token
   ```

   Both providers can use the same token.

Further details are in dcdash's documentation under "REST API and API tokens" (`docs/api.md`).

## Configuration

### DNS

`/etc/foreman-proxy/settings.d/dns.yml`:

```yaml
---
:enabled: https
:use_provider: dns_dcdash
```

`/etc/foreman-proxy/settings.d/dns_dcdash.yml`
(see [config/dns_dcdash.yml.example](config/dns_dcdash.yml.example)):

| Setting | Default | Meaning |
| --- | --- | --- |
| `:url` | — | URL of dcdash, for example `https://dcdash.example.com` |
| `:token_file` | — | File that contains the API token (its first line) |
| `:token` | — | The API token itself, if there is no `:token_file`. The smart proxy writes it to its debug log; prefer `:token_file` |
| `:ca_file` | system CAs | PEM file with the CA of dcdash's certificate |
| `:timeout` | `30` | Seconds to wait for dcdash |
| `:ttl` | `dns_ttl` | TTL of new records in seconds; default: `dns_ttl` of dns.yml; `0` uses the default of the dcdash DNS provider (automatic for Cloudflare) |
| `:providers` | all | dcdash DNS providers to use, in order of preference |
| `:zones` | — | Zone → provider, for zones that several providers have |
| `:zone_cache_seconds` | `300` | How long the list of zones is cached |

A record goes to the zone that has the longest match with its name, out of the zones that the
token's role may read. If several providers have that zone (split DNS), the first one in
`:providers` is used, unless `:zones` pins the zone to a provider.

### DHCP

`/etc/foreman-proxy/settings.d/dhcp.yml`:

```yaml
---
:enabled: https
:use_provider: dhcp_dcdash
:server: dcdash.example.com
# Optional: the subnets to manage, as network/netmask; default: all subnets of the servers.
#:subnets: [192.0.2.0/255.255.255.0]
```

`/etc/foreman-proxy/settings.d/dhcp_dcdash.yml`
(see [config/dhcp_dcdash.yml.example](config/dhcp_dcdash.yml.example)):

| Setting | Default | Meaning |
| --- | --- | --- |
| `:url`, `:token_file`, `:token`, `:ca_file`, `:timeout` | | as for DNS |
| `:servers` | all | dcdash DHCP servers to use, in order of preference |
| `:subnet_cache_seconds` | `60` | How long the list of subnets is cached |
| `:blacklist_duration_minutes` | `30` | How long a suggested free address isn't suggested again |
| `:next_server` | `foreman` | Next server of new reservations: `foreman` (Foreman's TFTP server), `local` (the smart proxy's own address in the host's subnet, Foreman's if it has none there) or `none` (no next server: Kea's default applies) |

If `:servers` is empty, the provider uses every DHCPv4 server the role may read, but only one
server of each Kea HA pair (dcdash's `haGroup`). When two servers have the same subnet, the
first server is used for it.

## How it works

### DNS

- **Conflict checks** use the records in dcdash, not DNS lookups, so caches and split DNS
  don't affect them. A record that already exists with the same value is accepted. If the name
  has a different value, the smart proxy answers 409, as it does with its other providers.
- **Names and values** are sent as fully qualified names with a trailing dot, so dcdash doesn't
  append the zone to them.
- **bind9 zones** are versioned by their SOA serial. If the zone changed between the lookup and
  the change, the provider tries again, up to three times.
- **Removing** a name removes all of its records of that type, except the records that dcdash
  marks as read-only.

### DHCP

- **Only IPv4 host reservations** whose identifier is the MAC address (`hw-address`) are
  shown to Foreman. Reservations by client ID or DUID are left alone.
- **Boot options:** Foreman's `nextServer` and `filename` are stored in the reservation's
  next-server and boot-file-name fields. A next server given as a host name is resolved to its
  IPv4 address. Foreman knows one TFTP server name per smart proxy; on a smart proxy with an
  address in each subnet, `:next_server: local` lets hosts load their boot files from the
  address in their own subnet.
- **HTTP boot:** UEFI firmware and GRUB's UEFI HTTP driver often can't resolve host names, so
  the host of an `http://` boot file URL is replaced by an IPv4 address: with
  `:next_server: local`, the smart proxy's own address in the host's subnet if the URL names
  this smart proxy, else the name's IPv4 address. `https://` URLs keep their host name for the
  certificate check.
  A boot file URL is stored as DHCP option 67 (dcdash's `bootFileOption`, always sent) instead
  of the `file` field: UEFI firmware prefers option 67, and the Debian installer would load a
  URL in the `file` field as its preseed file ("the preconfiguration file may be corrupt").
  This needs dcdash 0.12.1; TFTP file names stay in the `file` field and work with 0.12.0.
- **Free addresses** (`unused_ip`) are chosen from the reservations and leases in dcdash. The
  smart proxy may also ping candidate addresses (its `ping_free_ip` setting).
- **Leases** can't be deleted. Reservations from Kea's configuration file are read-only in
  dcdash, so they can't be deleted either.
- **Vendor options** (`<vendor>…`) are not supported.

## Development

The tests run against the smart proxy from GitHub (branch `develop`, or `SMART_PROXY_BRANCH`):

```sh
bundle install
bundle exec rake test
bundle exec rubocop
```

Without a local Ruby, `scripts/test.sh` runs both in a `ruby:3.3` container (docker or
podman).

**Releases:** set `VERSION` in `lib/smart_proxy_dcdash/version.rb` and the date of the
version in `CHANGELOG.md`, then push the tag `v<version>`. The workflow `release.yml` runs the
tests, builds the gem and the packages, creates the GitHub release with the notes from
`CHANGELOG.md` and pushes the gem to rubygems.org (secret `RUBYGEMS_TOKEN`, an API key with the
scope *Push rubygem*). Dependabot keeps the gems of the `Gemfile` and the GitHub Actions up to
date; the nfpm image in `scripts/packages.sh` is updated by hand.

## License

GPL-3.0-or-later, see [LICENSE](LICENSE).
