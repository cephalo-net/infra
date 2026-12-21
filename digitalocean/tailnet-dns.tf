# DNS names of the tailnet services: <dnsName>.cephalo.nikopoulos.xyz, an A record to the Tailscale
# IP of the node that runs the service (services.nix). Public records, but the 100.x addresses answer
# only inside the tailnet; who may connect is the tailnet policy. Clients add the port from
# services.nix. The values are in services.auto.tfvars.json, checked by scripts/tailnet-dns.sh.

variable "tailnet_services" {
  description = "dnsName -> node, for each tailnet service in services.nix."
  type        = map(string)
}

variable "tailnet_ips" {
  description = "node -> Tailscale IPv4 address (tailscale status). Stable while the node keeps its node key."
  type        = map(string)
}

# Declared so the file's service_domains entry is not an undeclared variable.
variable "service_domains" {
  description = "Public domain -> node, for reference."
  type        = map(string)
  default     = {}
}

resource "digitalocean_record" "tailnet_service" {
  for_each = var.tailnet_services
  domain   = digitalocean_domain.nikopoulos_xyz.id
  type     = "A"
  name     = "${each.key}.cephalo"
  value    = var.tailnet_ips[each.value]
  ttl      = 300
}

# The same for the nodes' own infrastructure that is not a hosted service: the binary cache
# (modules/cache.nix). Kept apart, because scripts/tailnet-dns.sh checks tailnet_services against
# services.nix.
variable "tailnet_infra" {
  description = "dnsName -> node, for infrastructure reached on the tailnet (the cache)."
  type        = map(string)
  default     = {}
}

resource "digitalocean_record" "tailnet_infra" {
  for_each = var.tailnet_infra
  domain   = digitalocean_domain.nikopoulos_xyz.id
  type     = "A"
  name     = "${each.key}.cephalo"
  value    = var.tailnet_ips[each.value]
  ttl      = 300
}
