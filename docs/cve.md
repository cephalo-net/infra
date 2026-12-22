# CVE detection

Status: current (v1), built 2026-12-22. Started on cuttlefish on 2026-12-18, rebuilt for nautilus and OpenRouter after cuttlefish went down.

[`cephalo-cve`](https://github.com/cephalo-net/cephalo-cve) finds known vulnerabilities (CVEs) in what every node runs and tracks each one as an issue in this repository. A daily scan on nautilus does this with a script around vulnix: no model, no pull request.

A second command, `cephalo-cve fix`, also updates nixpkgs, lets an agent triage what is left and opens a pull request. Nothing schedules it. The agent part will be designed again before it runs on its own.

- The scan: every day at 08:30 UTC (user timer `cephalo-cve` in `home/peter.nix`). Start one now: `systemctl --user start cephalo-cve`. Log: `journalctl --user -u cephalo-cve`.
- The fix step, by hand on nautilus: `cephalo-cve fix`.
- Try it without pushing anything: `CVE_DRY_RUN=1 cephalo-cve` (or `… fix`).
- Status page (tailnet only): <http://cve.cephalo.nikopoulos.xyz:8071/>.

## Flow

```mermaid
flowchart TB
  start["daily timer on nautilus, as peter"] --> scan["scan main: every node's system,<br/>vulnix on the runtime closure;<br/>Dependabot alerts of the service repositories"]
  scan --> issues["one issue per CVE (label cve)"]
  issues -. "only cephalo-cve fix, by hand" .-> lock["update nixpkgs and nixpkgs-unstable,<br/>scan again"]
  lock --> agent["agent: Claude Code on an OpenRouter model,<br/>in a sandbox; writes only decisions.json"]
  agent --> verify["cephalo-cve checks each decision<br/>and edits security/"]
  verify --> pr["cve/autofix pull request, auto-merge"]
  pr --> q["check (cve/ guard), merge queue, canaries"]
```

## What lives where

| Here | In cephalo-cve |
| --- | --- |
| `security/vulnix-whitelist.toml`: triaged CVEs, each with a reason and an end date | The harness (`harness/cve.sh`, `harness/track.py`) |
| `security/overrides.nix`: packages taken from nixos-unstable | The agent's instructions (`harness/agent.md`) |
| The user unit (`home/peter.nix`) and the place of the status page (`services.nix`) | The status page (`cephalo_cve_status/`) |
| The `cve/` guard in `ci.yml` | The tracker schema (README) |

## Sources of findings

- **vulnix** matches the package names and versions in each node's runtime closure against the NVD feeds. Only CVEs with a CVSS v3 score of at least 7.0 count, and those without a score. Matching by name gives false positives, so the rest needs triage.
- **Dependabot** alerts (high and critical) of the service repositories: vulnix cannot see npm, Go or Python dependencies inside a service. Dependabot opens the fix in that repository; cephalo-cve only tracks it.

## Decisions and their limits

This is `cephalo-cve fix`. The nixpkgs update comes first and needs no agent. For what is left, the agent decides per CVE: `false-positive`, `not-applicable`, `unfixed` or `override`. The harness, not the agent, applies the decisions:

- A decision about a CVE that is not in the scan, or without a reason, is dropped.
- The first three become whitelist entries that end within 30 days. So a triage always comes back for review, and a new version of the package is checked again. `UNFIXED:` marks a real CVE without a fix; the status page shows it as triaged, with that reason.
- An override is kept only if nixos-unstable has a newer version, every node still evaluates, and it adds at most 150 derivations to build. In the first test, the model claimed five fixes in unstable and none of them existed.
- `check` lets a `cve/` pull request change only the two files in `security/` and the `nixpkgs` and `nixpkgs-unstable` entries of `flake.lock`.

## Trust

- **The agent reads untrusted text** (CVE descriptions from NVD), and its transcript is published as a gist. So it runs in a bubblewrap sandbox: no home directory, no credentials, no shell and no web tool. It sees the findings, a copy of this public repository and the nixpkgs source, not the rest of `/nix/store`, which holds private service sources. It has the network only for the OpenRouter proxy on 127.0.0.1:8090.
- The worst a prompt injection can do is a wrong decision: a real CVE hidden for at most 30 days, with the reason in the pull request, the issue and the status page.
- The daily scan reads the same text, but only copies it, escaped, into the issues.
- The harness runs as `peter` and uses `peter`'s `gh` login to write the issues and, in the fix step, to push `cve/autofix` and open the pull request. It has no other credential.
- The issues and transcripts are public, like this repository: they list the open CVEs of the nodes.
