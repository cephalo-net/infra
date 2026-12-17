# DNS zones hosted at DigitalOcean. Imported 2026-12-16; moved to bigfin the same day; the
# karin droplet and the dead blog and social records removed 2026-12-17.
#
# The A records of the hosted services are not written here: they come from the grants in
# services.nix (scripts/dns-records.sh writes services.auto.tfvars.json before each plan).
# A new public service is one commit; the merge queue creates its record before the trial
# (docs/service-layer.md).

# The zones, by name. A granted domain must be one of these or a name inside one.
locals {
  zones = {
    "karin.ink"                = digitalocean_domain.karin_ink.id
    "nikopoulos.xyz"           = digitalocean_domain.nikopoulos_xyz.id
    "peterandveronicafor.life" = digitalocean_domain.peterandveronicafor_life.id
  }
  # The public address of each node that serves public services.
  node_ips = {
    bigfin = digitalocean_droplet.bigfin.ipv4_address
  }
}

resource "digitalocean_domain" "karin_ink" {
  name = "karin.ink"
}
resource "digitalocean_domain" "nikopoulos_xyz" {
  name = "nikopoulos.xyz"
}
resource "digitalocean_domain" "peterandveronicafor_life" {
  name = "peterandveronicafor.life"
}

variable "service_domains" {
  description = "Public domain -> node, from the grants in services.nix (scripts/dns-records.sh)."
  type        = map(string)
}

locals {
  # For each domain: its zone (the longest matching zone name) and its name inside the zone.
  service_records = {
    for domain, node in var.service_domains : domain => {
      zone = one([for z in keys(local.zones) : z if domain == z || endswith(domain, ".${z}")])
      node = node
    }
  }
}

# One A record per public domain of a hosted service, pointing at the node that serves it.
resource "digitalocean_record" "service" {
  for_each = local.service_records
  domain   = local.zones[each.value.zone]
  type     = "A"
  name     = each.key == each.value.zone ? "@" : trimsuffix(each.key, ".${each.value.zone}")
  value    = local.node_ips[each.value.node]
  ttl      = 3600

  lifecycle {
    precondition {
      condition     = each.value.zone != null
      error_message = "${each.key} is not inside a zone managed in dns.tf."
    }
    precondition {
      condition     = contains(keys(local.node_ips), each.value.node)
      error_message = "${each.key} is placed on ${each.value.node}, which has no public address in dns.tf."
    }
  }
}

# The hand-written records of 2026-12-16 became generated ones; same records, new addresses.
moved {
  from = digitalocean_record.karin_ink_apex
  to   = digitalocean_record.service["karin.ink"]
}
moved {
  from = digitalocean_record.nikopoulos_xyz["@"]
  to   = digitalocean_record.service["nikopoulos.xyz"]
}
moved {
  from = digitalocean_record.nikopoulos_xyz["rss"]
  to   = digitalocean_record.service["rss.nikopoulos.xyz"]
}
moved {
  from = digitalocean_record.wedding_apex
  to   = digitalocean_record.service["peterandveronicafor.life"]
}
moved {
  from = digitalocean_record.nikopoulos_xyz_hello
  to   = digitalocean_record.service["hello.nikopoulos.xyz"]
}

# karin.ink mail through Resend (Directus password resets): not a hosted service, written by hand.
resource "digitalocean_record" "karin_ink_resend_dkim" {
  domain = digitalocean_domain.karin_ink.id
  type   = "TXT"
  name   = "resend._domainkey"
  value  = "p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDCLspOj+rqmm500GEQs45IFdYMVHCno/hf+P3gzS8JTGaztpRmJgJfebUGzu19RSATPDYPf78ybngjxzeXpHzH8+4qlOa7IkmiB0M6Na/MpXbRCDLRuRMMxS2uXGjTB5Vvavj6dei6o+L7SCzpmzpV+nrg9DzitdEK1Sz9QARY+wIDAQAB"
  ttl    = 3600
}
resource "digitalocean_record" "karin_ink_resend_rsend" {
  domain = digitalocean_domain.karin_ink.id
  type   = "CNAME"
  name   = "rsend"
  value  = "rsend.forge.rmta.net."
  ttl    = 43200
}
resource "digitalocean_record" "karin_ink_resend_send" {
  domain = digitalocean_domain.karin_ink.id
  type   = "CNAME"
  name   = "send"
  value  = "send.forge.rmta.net."
  ttl    = 43200
}
