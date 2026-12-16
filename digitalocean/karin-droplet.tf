# The karin.ink droplet (Ubuntu), until bigfin replaces it. Imported 2026-12-16.
# Only what DigitalOcean holds is managed here; the system inside is not.
resource "digitalocean_droplet" "karin" {
  name       = "ubuntu-s-1vcpu-1gb-35gb-intel-nyc1-01"
  region     = "nyc1"
  size       = "s-2vcpu-2gb"
  image      = "160232537"
  vpc_uuid   = "51c323bb-61f0-4180-a969-051252ef207f"
  monitoring = true
  ipv6       = false
  backups    = false

  lifecycle {
    # The image and first-boot settings only matter when a droplet is created.
    ignore_changes  = [image, user_data, ssh_keys]
    prevent_destroy = true
  }
}

import {
  to = digitalocean_droplet.karin
  id = "439937036"
}
