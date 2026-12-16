# State backend: a private Spaces bucket, created by hand once (SETUP.md).
# Not secret. Spaces speaks the S3 API; the region field is required but unused.
bucket = "cephalo-net-tofu-state"
key    = "digitalocean/terraform.tfstate"
region = "us-east-1"
endpoints = {
  s3 = "https://nyc3.digitaloceanspaces.com"
}
skip_credentials_validation = true
skip_region_validation      = true
skip_requesting_account_id  = true
skip_metadata_api_check     = true
skip_s3_checksum            = true
