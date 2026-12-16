# bigfin: the public edge, NixOS. Replaces the karin droplet (karin-droplet.tf).
# Created from Ubuntu, then installed with nixos-anywhere over SSH (SETUP.md); after that
# the system inside comes from hosts/bigfin through the merge queue, never from here.

# Public key for the one install over SSH. Its private key is on cuttlefish only.
data "digitalocean_ssh_key" "install" {
  name = "cephalo-install"
}

resource "digitalocean_droplet" "bigfin" {
  name       = "bigfin"
  region     = "nyc1"
  size       = "s-1vcpu-2gb"
  image      = "ubuntu-24-04-x64"
  ssh_keys   = [data.digitalocean_ssh_key.install.id]
  monitoring = false # the DigitalOcean agent does not run on NixOS
  ipv6       = false
  backups    = false

  lifecycle {
    # The image and keys only matter when the droplet is created; NixOS replaces them.
    ignore_changes  = [image, ssh_keys, user_data]
    prevent_destroy = true
  }
}

resource "digitalocean_firewall" "bigfin" {
  name        = "bigfin"
  droplet_ids = [digitalocean_droplet.bigfin.id]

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
  # Tailscale direct connections.
  inbound_rule {
    protocol         = "udp"
    port_range       = "41641"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  # For the install only (nixos-anywhere). NixOS runs no sshd; this rule goes after the install.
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

output "bigfin_ipv4" {
  value = digitalocean_droplet.bigfin.ipv4_address
}
