# Cloud firewall of the karin droplet. Until 2026-12-16 it allowed every inbound TCP port,
# which exposed Directus on 8055 and an SMTP server on 25.
resource "digitalocean_firewall" "karin" {
  name        = "p1-firewall"
  droplet_ids = [digitalocean_droplet.karin.id]

  # Websites.
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  # Public SSH: only until the wedding deploy moves to Tailscale. Then this rule goes.
  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  # Tailscale direct connections (otherwise traffic goes through a DERP relay).
  inbound_rule {
    protocol         = "udp"
    port_range       = "41641"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "tcp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}
