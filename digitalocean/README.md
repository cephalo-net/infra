# digitalocean

DigitalOcean resources (droplets, cloud firewalls, DNS) as OpenTofu code. The design is in
[docs/operator-layer.md](../docs/operator-layer.md).

- Change resources only through pull requests. CI posts the plan on the pull request and
  applies after the merge. A plan that deletes or replaces anything waits for the owner's
  approval (environment `infra-destroy`).
- Run commands in the dev shell: `nix develop -c tofu -chdir=digitalocean fmt`.
- Existing resources are brought in with `scripts/do-import.sh`, which lists them as `import`
  blocks; the resources are written by hand. Imported on 2026-12-16: the karin droplet, its
  firewall, and the karin.ink, nikopoulos.xyz and peterandveronicafor.life zones.
