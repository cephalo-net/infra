# apply: put a configuration on a host (DEPLOY_HOST, default cuttlefish). Used by the trial, by the deploy
# after a merge, and to return to main after a failed trial.
#
#   apply run <flake-dir>      build on the host, then switch or reboot
#   apply confirm              after a passing health check: make a rebooted build permanent
#   apply revert <main-dir>    after a failing health check: return to main
#
# The switch-or-reboot rule is the one the NixOS system.autoUpgrade module uses
# with allowReboot: compare initrd, kernel and kernel-modules with the booted system.
#
# State between the subcommands is kept in $APPLY_STATE (default ./.apply-state).

HOST="${DEPLOY_HOST:-cuttlefish}"
TARGET="deploy@${HOST}"
STATE="${APPLY_STATE:-./.apply-state}"
REBOOT_WAIT="${REBOOT_WAIT:-600}"
PROFILE=/nix/var/nix/profiles/system

# nix copy opens its own SSH connection; give it the same options as ssh_.
# A new runner knows no host keys. The tailnet already authenticates the host.
export NIX_SSHOPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10"

ssh_() {
  ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "$TARGET" "$@"
}

# systemd-boot entry for a system path. NixOS 26.11 names entries by hash
# (nixos-<hash>.conf), so find the entry whose init= points at that system.
entry_for() {
  local system="$1" entry
  entry=$(ssh_ "sudo grep -l 'init=${system}/init' /boot/loader/entries/*.conf | head -n 1")
  [[ -n "$entry" ]] || {
    echo "No boot entry for ${system}" >&2
    return 1
  }
  basename "$entry"
}

# The boot loader on the host: systemd-boot (cuttlefish, nautilus) or GRUB (bigfin).
loader() {
  if ssh_ test -d /boot/loader/entries; then echo systemd-boot; else echo grub; fi
}

generation() {
  # /nix/var/nix/profiles/system -> system-42-link -> 42
  ssh_ readlink "$PROFILE" | sed -E 's/^system-([0-9]+)-link$/\1/'
}

deploy_() {
  local flake="$1"
  shift
  deploy --skip-checks --hostname "$HOST" "$@" "${flake}#${HOST}"
}

wait_for_host() {
  local deadline=$((SECONDS + REBOOT_WAIT))
  sleep 30
  until ssh_ true 2>/dev/null; do
    if ((SECONDS > deadline)); then
      echo "${HOST} is not back after ${REBOOT_WAIT}s" >&2
      return 1
    fi
    sleep 10
  done
}

run() {
  local flake="${1:?flake dir}"
  local drv out booted new current_gen current_entry new_entry

  drv=$(nix eval --raw "${flake}#nixosConfigurations.${HOST}.config.system.build.toplevel.drvPath")
  echo "Building ${drv} on ${HOST}"
  nix copy --derivation --to "ssh-ng://${TARGET}" "$drv"
  out=$(ssh_ nix-store --realise "$drv" | tail -n 1)

  booted=$(ssh_ readlink /run/booted-system/{initrd,kernel,kernel-modules})
  new=$(ssh_ readlink "${out}"/{initrd,kernel,kernel-modules})

  if [[ "$booted" == "$new" ]]; then
    echo "No boot change: switch with deploy-rs (autoRollback, magicRollback)"
    deploy_ "$flake"
    echo "mode=switch" >"$STATE"
    return 0
  fi

  if [[ "$(loader)" == grub ]]; then
    # GRUB (bigfin): no one-time entry. The new build becomes the default and the host reboots;
    # a build that does not come up needs the console (DigitalOcean recovery).
    echo "Boot change on GRUB: reboot into the new build"
    current_gen=$(generation)
    deploy_ "$flake" --boot
    printf 'mode=reboot-grub\ncurrent_gen=%s\nout=%s\n' "$current_gen" "$out" >"$STATE"
    ssh_ sudo systemctl reboot || true
    wait_for_host
    if [[ "$(ssh_ readlink -f /run/booted-system)" != "$out" ]]; then
      echo "The host did not boot the new build" >&2
      return 1
    fi
    return 0
  fi

  echo "Boot change: one-time boot into the new build"
  current_gen=$(generation)
  current_entry=$(entry_for "$(ssh_ readlink -f "$PROFILE")")
  deploy_ "$flake" --boot
  new_entry=$(entry_for "$out")
  printf 'mode=reboot\ncurrent_gen=%s\ncurrent_entry=%s\nnew_entry=%s\nout=%s\n' \
    "$current_gen" "$current_entry" "$new_entry" "$out" >"$STATE"

  # The current generation stays the default; only the next boot uses the new one.
  ssh_ sudo bootctl set-default "$current_entry"
  ssh_ sudo bootctl set-oneshot "$new_entry"
  ssh_ sudo systemctl reboot || true
  wait_for_host

  if [[ "$(ssh_ readlink -f /run/booted-system)" != "$out" ]]; then
    echo "The boot fell back to the previous generation" >&2
    return 1
  fi
}

confirm() {
  # shellcheck disable=SC1090
  source "$STATE"
  if [[ "${mode:-}" == "reboot" ]]; then
    ssh_ sudo bootctl set-default "$new_entry"
    echo "${new_entry} is now the boot default"
  fi
}

revert() {
  local main_flake="${1:?main dir}"
  # shellcheck disable=SC1090
  [[ -f "$STATE" ]] && source "$STATE"
  if [[ "${mode:-}" == "reboot-grub" ]]; then
    echo "Returning to generation ${current_gen} with a reboot (GRUB)"
    ssh_ sudo nix-env -p "$PROFILE" --switch-generation "$current_gen"
    ssh_ sudo "$PROFILE/bin/switch-to-configuration" boot
    ssh_ sudo systemctl reboot || true
    wait_for_host
    return 0
  fi
  if [[ "${mode:-}" == "reboot" ]]; then
    echo "Returning to generation ${current_gen} with a reboot"
    ssh_ sudo nix-env -p "$PROFILE" --switch-generation "$current_gen"
    ssh_ sudo bootctl set-default "$current_entry"
    ssh_ sudo systemctl reboot || true
    wait_for_host
  else
    echo "Returning to main with deploy-rs"
    deploy_ "$main_flake"
  fi
}

cmd="${1:-}"
shift || true
case "$cmd" in
  run) run "$@" ;;
  confirm) confirm ;;
  revert) revert "$@" ;;
  *)
    echo "usage: apply run <flake-dir> | confirm | revert <main-dir>" >&2
    exit 2
    ;;
esac
