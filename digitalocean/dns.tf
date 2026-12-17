# DNS zones hosted at DigitalOcean. Imported 2026-12-16; moved to bigfin the same day.
locals {
  # The public edge: every live site points here.
  edge_ip = digitalocean_droplet.bigfin.ipv4_address
  # The old karin droplet. Only blog and social still point here: they serve nothing, and
  # deleting a record needs the owner (infra-destroy), so they wait for the droplet's shutdown.
  karin_ip = "24.199.81.203"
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

# karin.ink
resource "digitalocean_record" "karin_ink_apex" {
  domain = digitalocean_domain.karin_ink.id
  type   = "A"
  name   = "@"
  value  = local.edge_ip
  ttl    = 3600
}
# Resend (Directus password-reset mail): DKIM and the bounce/tracking hosts.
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

# nikopoulos.xyz
# The live names point to the edge; blog and social to the old droplet (see locals).
resource "digitalocean_record" "nikopoulos_xyz" {
  for_each = { "@" = local.edge_ip, "rss" = local.edge_ip, "blog" = local.karin_ip, "social" = local.karin_ip }
  domain   = digitalocean_domain.nikopoulos_xyz.id
  type     = "A"
  name     = each.key
  value    = each.value
  ttl      = 3600
}

# peterandveronicafor.life (wedding site)
resource "digitalocean_record" "wedding_apex" {
  domain = digitalocean_domain.peterandveronicafor_life.id
  type   = "A"
  name   = "@"
  value  = local.edge_ip
  ttl    = 3600
}


# hello.nikopoulos.xyz: the cephalo-hello demo service (nikopoulospet/cephalo-hello) on bigfin.
resource "digitalocean_record" "nikopoulos_xyz_hello" {
  domain = digitalocean_domain.nikopoulos_xyz.id
  type   = "A"
  name   = "hello"
  value  = local.edge_ip
  ttl    = 3600
}
