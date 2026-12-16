# Changelog

## 0.1.0 (unreleased)

- dns_dcdash: create and remove A, AAAA, CNAME, PTR and SRV records through dcdash, in any
  zone of any dcdash DNS provider (Cloudflare, bind9, Active Directory).
- dhcp_dcdash: subnets, reservations and leases of Kea servers through dcdash; create and
  delete host reservations with next-server and boot file name.
- Needs dcdash 0.12 (API tokens for the REST API).
