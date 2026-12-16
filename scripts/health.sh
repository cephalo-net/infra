# health: check a host (DEPLOY_HOST, default cuttlefish) from outside, over the tailnet. Exits 0 when healthy.
# Retries for up to $HEALTH_TIMEOUT seconds (default 180).

HOST="${DEPLOY_HOST:-cuttlefish}"
TARGET="deploy@${HOST}"
TIMEOUT="${HEALTH_TIMEOUT:-180}"

ssh_() {
  ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "$TARGET" "$@"
}

check() {
  echo "- SSH answers"
  ssh_ true || return 1

  echo "- No failed system units"
  local failed
  failed=$(ssh_ systemctl --failed --no-legend --plain) || return 1
  if [[ -n "$failed" ]]; then
    echo "$failed"
    return 1
  fi

  echo "- Tailscale is running"
  ssh_ tailscale status --peers=false >/dev/null || return 1

  echo "- Ollama answers (where it runs)"
  ssh_ 'if systemctl cat ollama.service >/dev/null 2>&1; then curl -sf http://127.0.0.1:11434/api/version; else echo "no Ollama on this host"; fi' || return 1
  echo

  echo "- Hosted services (cephalo-health)"
  ssh_ 'if command -v cephalo-health >/dev/null; then cephalo-health; else echo "no service layer yet"; fi' || return 1

  echo "- GPU driver and kernel module match"
  ssh_ 'if command -v nvidia-smi >/dev/null; then nvidia-smi -L; else echo "no GPU in this configuration"; fi' ||
    return 1
}

deadline=$((SECONDS + TIMEOUT))
until check; do
  if ((SECONDS > deadline)); then
    echo "Health check failed after ${TIMEOUT}s" >&2
    exit 1
  fi
  echo "Not healthy yet, retrying in 15s"
  sleep 15
done
echo "Healthy"
