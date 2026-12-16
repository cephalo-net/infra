# DigitalOcean resources as code (docs/operator-layer.md).
# CI plans on each pull request and applies after each merge to main
# (.github/workflows/digitalocean.yml). Never run `tofu apply` by hand.
terraform {
  required_version = ">= 1.10"

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.0"
    }
  }

  # State lives in a private DigitalOcean Spaces bucket. The settings are in
  # backend.hcl (not secret); the access key comes from AWS_ACCESS_KEY_ID and
  # AWS_SECRET_ACCESS_KEY. `tofu init -backend-config=backend.hcl`.
  backend "s3" {}
}

# The token comes from DIGITALOCEAN_TOKEN: read-only for plans, read-write for applies.
provider "digitalocean" {}
