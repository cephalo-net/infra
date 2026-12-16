# DNS zones hosted at DigitalOcean. Imported 2026-12-16.
locals {
  karin_ip = "24.199.81.203" # the karin droplet; bigfin's address replaces it at the move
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
  value  = local.karin_ip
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
resource "digitalocean_record" "nikopoulos_xyz" {
  for_each = toset(["@", "blog", "rss", "social"])
  domain   = digitalocean_domain.nikopoulos_xyz.id
  type     = "A"
  name     = each.key
  value    = local.karin_ip
  ttl      = 3600
}

# peterandveronicafor.life (wedding site)
resource "digitalocean_record" "wedding_apex" {
  domain = digitalocean_domain.peterandveronicafor_life.id
  type   = "A"
  name   = "@"
  value  = local.karin_ip
  ttl    = 3600
}

import {
  to = digitalocean_domain.karin_ink
  id = "karin.ink"
}
import {
  to = digitalocean_domain.nikopoulos_xyz
  id = "nikopoulos.xyz"
}
import {
  to = digitalocean_domain.peterandveronicafor_life
  id = "peterandveronicafor.life"
}
import {
  to = digitalocean_record.karin_ink_apex
  id = "karin.ink,1801885150"
}
import {
  to = digitalocean_record.karin_ink_resend_dkim
  id = "karin.ink,1901508774"
}
import {
  to = digitalocean_record.karin_ink_resend_rsend
  id = "karin.ink,1901508789"
}
import {
  to = digitalocean_record.karin_ink_resend_send
  id = "karin.ink,1901508835"
}
import {
  to = digitalocean_record.nikopoulos_xyz["@"]
  id = "nikopoulos.xyz,1749734190"
}
import {
  to = digitalocean_record.nikopoulos_xyz["blog"]
  id = "nikopoulos.xyz,1762949814"
}
import {
  to = digitalocean_record.nikopoulos_xyz["rss"]
  id = "nikopoulos.xyz,1786737552"
}
import {
  to = digitalocean_record.nikopoulos_xyz["social"]
  id = "nikopoulos.xyz,1762949796"
}
import {
  to = digitalocean_record.wedding_apex
  id = "peterandveronicafor.life,1786737384"
}
