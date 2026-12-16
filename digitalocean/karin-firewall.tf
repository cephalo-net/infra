# Cloud firewall of the karin droplet, imported as it is on 2026-12-16.
# It allows every inbound TCP port; a follow-up change narrows it.
resource "digitalocean_firewall" "karin" {
  name        = "p1-firewall"
  droplet_ids = [digitalocean_droplet.karin.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "all"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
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

import {
  to = digitalocean_firewall.karin
  id = "282e4d22-2ae7-49f0-a0d3-d41cb975c679"
}
