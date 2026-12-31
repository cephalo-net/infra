# Storage, backup and restore

Status: proposed. Last updated 2026-12-16. Solves the storage and backup part of problem 6 in [design-backlog.md](design-backlog.md). Nothing here is built yet.

nautilus is the storage host of cephalo net: it holds the backups, the Nix binary cache and bulk data. It does not hold anything that is needed to recover nautilus itself, or the home network. That stays off site.

## What goes where

| Data | Where | Why |
| --- | --- | --- |
| Backups of all hosts (bigfin's Directus database and uploads, state on cuttlefish) | nautilus, first copy | Storage role, home network speed |
| Off-site copy of the backups | A cloud bucket with object lock | One house is one failure: fire, theft, flood, a long outage. Object lock keeps old backups even if nautilus is compromised |
| Nix binary cache: CUDA builds, site packages, host closures | nautilus | cuttlefish builds CUDA and pulls the results at home network speed. A lost cache costs only build time |
| Bulk data: datasets, media, model archives | nautilus | The large, slow disks are for this |
| OpenTofu state | DigitalOcean Spaces (versioning on) | Needed exactly when something is broken. It must not depend on nautilus or the home network, and GitHub runners reach it without the tailnet |
| sops admin key, restic repository passwords, provider admin credentials | The owner's password manager | Needed to rebuild nautilus. A backup that only nautilus can decrypt is lost with nautilus |
| Live data of a service | The host that runs the service | nautilus keeps copies, not the working data. Directus's database stays on bigfin |

## nautilus hardware and disks

nautilus is storage only. It is not a test machine: the install rehearsal on 2026-12-13 was a one-off.

- **OS disk: a SanDisk Optimus GX 7100 1 TB NVMe drive** (since 2026-12-31), replacing a 2.5" laptop HDD that failed its SMART extended self-test. SATA Operation is AHCI (Dell token 0x0138, set with `smbios-token-ctl --activate --token-id=0x0138`); in "RAID On" the NVMe drive is hidden from Linux. The running system was copied over with rsync under the same partition labels (`disk-main-ESP`, `disk-main-root`), no reinstall. The old HDD stays attached with its labels renamed to `old-ESP` and `old-root`, unused.
- **Data disks: ZFS**, as a mirror or RAIDZ, depending on the number of disks. One dataset for each use: `backup`, `nix-cache`, `bulk`. Compression on.
- The configuration imports and mounts the pool. The install never formats the data disks, so a reinstall of the OS disk keeps them.
- **Monthly scrub** (`services.zfs.autoScrub`) and **SMART monitoring** (`services.smartd`). A failure in either is an alert.
- **A UPS** with `services.apcupsd` or NUT, so a power cut shuts down cleanly. **A wired network connection** if possible.
- The health check adds: pool `ONLINE`, last scrub without errors, free space above 20 %.

## Backups

```mermaid
flowchart LR
  subgraph Edge[bigfin, public edge]
    kd[Directus SQLite + uploads]
  end
  subgraph Home[nautilus]
    pull[backup-pull timer<br/>SSH to bigfin, SQLite .backup, rsync uploads]
    repo[(restic repository<br/>ZFS dataset backup)]
    cf[backups from cuttlefish]
  end
  off[(Off-site bucket<br/>object lock)]
  pull -- Tailscale SSH, one way --> kd
  pull --> repo
  cf --> repo
  repo -- restic copy, nightly --> off
```

- **nautilus pulls; bigfin never pushes.** The servers can reach bigfin, and bigfin reaches nothing (tailnet policy). Each night, nautilus logs in to bigfin through Tailscale SSH, takes a SQLite `.backup` and copies the uploads, then stores them in restic. A compromised bigfin cannot reach or delete any backup.
- Other servers back up to nautilus over the tailnet, to a restic REST server in append-only mode.
- **Retention:** 7 daily, 4 weekly and 12 monthly snapshots, in each repository.
- **Off-site:** each night `restic copy` sends new snapshots to a bucket with object lock, for example Backblaze B2. The bucket and its lifecycle rules are OpenTofu code in this repository, like the DigitalOcean resources. Object lock is longer than the retention, so no one can delete history early: not a compromised nautilus, and not someone who can merge.
- **Restore test, monthly:** restore the newest snapshot to a temporary directory, run `PRAGMA integrity_check` on the database, compare the file count of the uploads, and record the result. A failure is an alert. A backup that was never restored does not count.
- **Encryption:** restic encrypts every repository. The passwords are sops secrets on nautilus and are also in the owner's password manager.

## Nix binary cache

Built (2026-12-21) for deployment v2; the details are in [deployment.md](deployment.md).

- **Not on nautilus any more** (2026-12-21): the cache is the private Spaces bucket `cephalo-nix-cache` (`modules/cache.nix`), with no server. Every node substitutes from it with a read key; CI writes and signs. A node that is down no longer blocks merges, and the cache does not sit on nautilus's disk. Details in [deployment.md](deployment.md).
- Losing the cache costs a rebuild, a new signing key and one pull request that trusts it. A node that was offline then waits for the next release.

## Trust

nautilus holds copies of the data of every host, so it is the most valuable host.

- Anyone who can merge to this repository is root on nautilus and can delete local backups. The object-locked off-site copy is the protection against this, not append-only mode, which protects only against clients.
- nautilus reaches bigfin only for the backup pull, as a dedicated backup user on bigfin that can read the Directus data and nothing else.
- Bulk data shares (NFS or SMB over the tailnet) are designed when the first need appears.

## Recovery from zero

What is needed to rebuild everything if nautilus and cuttlefish are both lost:

1. The owner's password manager: the sops admin key, the restic passwords, the Tailscale, DigitalOcean, GitHub and bucket admin credentials.
2. This repository on GitHub.
3. OpenTofu state in Spaces.
4. The off-site backup bucket.

None of these is on a host at home.

## Rollout

One pull request for each step.

1. The ZFS pool on nautilus, with scrub, SMART and the health checks. Needs the HDDs.
2. The restic repository and the backup pull from bigfin, after the tailnet policy lets the servers reach bigfin. First restore test.
3. The off-site bucket in OpenTofu, and `restic copy`. Deferred: not built until the owner asks.
4. The binary cache: done, in Spaces rather than on nautilus (deployment.md).
5. A UPS and a wired connection: hardware, outside the repository.

The secret layer (proposed in pull request 18) must exist before step 2, for the restic passwords.
