# DNS for karin.ink. The domain and its existing records (A, www, Resend's mail records)
# are imported later with scripts/do-import.sh; until then OpenTofu manages only the
# records defined here.

# Marks the zone as managed from cephalo-net/infra. Harmless: nothing reads it.
resource "digitalocean_record" "karin_ink_managed_by" {
  domain = "karin.ink"
  type   = "TXT"
  name   = "_managed-by"
  value  = "cephalo-net/infra opentofu"
  ttl    = 3600
}
