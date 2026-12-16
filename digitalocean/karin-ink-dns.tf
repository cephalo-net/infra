# The first record OpenTofu created (2026-12-16). The zone and its other records are in dns.tf.

# Marks the zone as managed from cephalo-net/infra. Harmless: nothing reads it.
resource "digitalocean_record" "karin_ink_managed_by" {
  domain = digitalocean_domain.karin_ink.id
  type   = "TXT"
  name   = "_managed-by"
  value  = "cephalo-net/infra opentofu"
  ttl    = 3600
}
