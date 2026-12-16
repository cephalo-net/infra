#!/usr/bin/env bash
# migrate-from-karin: copy the state of the karin.ink droplet's services to bigfin. Run on a
# server (cuttlefish) during the move; the tailnet policy's temporary rule lets servers log in
# to bigfin as root. The source is a copy of the karin droplet made from a snapshot, reached with
# the install key, so the live droplet is never touched.
#   scripts/migrate-from-karin.sh <source-ip>
set -euo pipefail

SRC=(ssh -i "$HOME/.ssh/cephalo-install" -o UserKnownHostsFile=/tmp/clone_known -o StrictHostKeyChecking=accept-new "root@$1")
DST=(ssh -o BatchMode=yes root@bigfin)

echo "Stopping the services on both sides"
"${SRC[@]}" 'docker stop karinink-directus-directus-1 freshrss >/dev/null'
"${DST[@]}" 'systemctl stop podman-karin-ink-directus podman-freshrss'

echo "Directus: database (consistent copy) and uploads"
"${SRC[@]}" 'cd /var/www/karin.ink-directus && rm -f /tmp/data.db && sqlite3 database/data.db ".backup /tmp/data.db" && tar --numeric-owner -cf - -C /tmp data.db -C /var/www/karin.ink-directus uploads' |
  "${DST[@]}" 'set -e; d=/var/lib/karin-ink-directus; rm -rf $d/database/* $d/uploads; tar --numeric-owner -xf - -C $d; mv $d/data.db $d/database/data.db; chown -R 1000:1000 $d/database $d/uploads'

echo "FreshRSS: data and extensions"
"${SRC[@]}" 'tar --numeric-owner -cf - -C /var/lib/docker/volumes/freshrss_data/_data . ' |
  "${DST[@]}" 'set -e; rm -rf /var/lib/freshrss/data; mkdir -p /var/lib/freshrss/data; tar --numeric-owner -xf - -C /var/lib/freshrss/data'
"${SRC[@]}" 'tar --numeric-owner -cf - -C /var/lib/docker/volumes/freshrss_extensions/_data . ' |
  "${DST[@]}" 'set -e; rm -rf /var/lib/freshrss/extensions; mkdir -p /var/lib/freshrss/extensions; tar --numeric-owner -xf - -C /var/lib/freshrss/extensions'

echo "Starting the services on bigfin"
"${DST[@]}" 'systemctl start podman-karin-ink-directus podman-freshrss'
"${DST[@]}" 'sqlite3 /var/lib/karin-ink-directus/database/data.db "select count(*) from artworks;" 2>/dev/null || nix-shell -p sqlite --run "sqlite3 /var/lib/karin-ink-directus/database/data.db \"pragma integrity_check; select count(*) from artworks;\""'
