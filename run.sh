#!/usr/bin/env bash
#
# Start ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS (Loom package) on 0.0.0.0:8000.
#
# The model is downloaded on first run (resumable) with `uvx`, then served by
# the `hrx-loom` runtime, also via `uvx`. Nothing is installed globally.
#
# Requirements:
#   - uv/uvx  (https://docs.astral.sh/uv/)
#   - Linux x86-64, glibc >= 2.39, Python >= 3.12
#   - AMD Strix Halo (gfx1151); ~40 GB free disk for the full package
#
# Overridable environment variables:
#   HOST=0.0.0.0 PORT=8000 MODEL_DIR=./qwen4-masterclass
#   PRESET=vision-mtp-1m-c8
#   MEMORY_BYTES=110000000000 DEVICE='amdgpu://?completion_spin_ns=4294967295'
#   HRX_LOOM_VERSION=0.3.0 FORCE_DOWNLOAD=1
#   REQUEST_LOGS=1 (0 disables request telemetry on stdout)
#   LOG_FILE=<path> (optional: persist server stdout to a file; default console only)
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_REPO="${MODEL_REPO:-ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS}"
MODEL_DIR="${MODEL_DIR:-$SCRIPT_DIR/qwen4-masterclass}"
LOG_FILE="${LOG_FILE:-}"
REQUEST_LOGS="${REQUEST_LOGS:-1}"
HOST="${HOST:-0.0.0.0}"
PORT="${PORT:-8000}"
BASE_URL="${BASE_URL:-http://127.0.0.1:$PORT}"
PRESET="${PRESET:-vision-mtp-1m-c8}"
MEMORY_BYTES="${MEMORY_BYTES:-110000000000}"
POOL_BACKING="${POOL_BACKING:-elastic}"
DEVICE="${DEVICE:-amdgpu://?completion_spin_ns=4294967295}"
HRX_LOOM_VERSION="${HRX_LOOM_VERSION:-0.3.0}"
MARKER="$MODEL_DIR/.download-complete"

log()  { printf '[run.sh] %s\n' "$*"; }
die()  { printf '[run.sh] ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight --
command -v uvx >/dev/null 2>&1 || die "uvx not found. Install uv first:
  curl -LsSf https://astral.sh/uv/install.sh | sh
(or: https://docs.astral.sh/uv/getting-started/installation/)"

python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 12) else 1)' 2>/dev/null \
  || die "Python >= 3.12 is required (found: $(python3 --version 2>&1 || echo none))."

glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}')"
if [ -n "$glibc" ] && [ "$(printf '%s\n' 2.39 "$glibc" | sort -V | head -n1)" != "2.39" ]; then
  log "WARNING: glibc $glibc detected; the Loom wheel needs glibc >= 2.39 (Ubuntu 24.04+)."
fi

if [ "$REQUEST_LOGS" = "1" ] && ! command -v curl >/dev/null 2>&1; then
  log "WARNING: curl not found; disabling request logs (REQUEST_LOGS=0)."
  REQUEST_LOGS=0
fi

# ----------------------------------------------------------------- download --
model_present() {
  [ -f "$MODEL_DIR/model.json" ] &&
  [ -f "$MODEL_DIR/tokenizer.json" ] &&
  [ -f "$MODEL_DIR/parameter/winner-v5e-core-00001-of-00002.gguf" ] &&
  [ -f "$MODEL_DIR/parameter/ple-00002-of-00002.gguf" ] &&
  [ -f "$MODEL_DIR/parameter/mtp-foundry-g4.gguf" ] &&
  [ -f "$MODEL_DIR/parameter/mmproj-Qwen4-35B-A3B-BF16.gguf" ]
}

if [ "${FORCE_DOWNLOAD:-0}" != "1" ] && model_present && [ -f "$MARKER" ]; then
  log "Model already present in $MODEL_DIR (set FORCE_DOWNLOAD=1 to re-check)."
else
  mkdir -p "$MODEL_DIR"
  parent="$(dirname "$MODEL_DIR")"
  free_kb="$(df -Pk "$parent" | awk 'NR==2 {print $4}')"
  need_kb=$((41 * 1024 * 1024))
  if [ -n "$free_kb" ] && [ "$free_kb" -lt "$need_kb" ]; then
    log "WARNING: only $((free_kb / 1024 / 1024)) GiB free in $parent; the package needs ~40 GiB."
  fi

  log "Checking/downloading $MODEL_REPO with uvx (resumable)..."
  uvx --from 'huggingface_hub>=0.34' hf download "$MODEL_REPO" \
    --local-dir "$MODEL_DIR" \
    --max-workers 8

  model_present || die "download finished but expected model files are missing in $MODEL_DIR."
  touch "$MARKER"
  log "Download complete."
fi

# -------------------------------------------------------------------- serve --
if [ -n "$LOG_FILE" ]; then
  mkdir -p "$(dirname "$LOG_FILE")"
  log "Server output will also be written to $LOG_FILE"
fi

FOLLOWER_PID=""
cleanup() {
  trap - EXIT INT TERM
  if [ -n "$FOLLOWER_PID" ]; then
    kill "$FOLLOWER_PID" 2>/dev/null || true
    if command -v pkill >/dev/null 2>&1; then
      pkill -TERM -P "$FOLLOWER_PID" 2>/dev/null || true
    fi
    wait "$FOLLOWER_PID" 2>/dev/null || true
  fi
}

# loom-serve has no stdout access log: request events are model-scoped
# telemetry. Follow them by default and print only request_* events to stdout.
follow_requests() {
  local model="${MODEL:-}"
  while [ -z "$model" ]; do
    model="$(curl -sS --fail -m 2 "$BASE_URL/v1/models" 2>/dev/null |
      python3 -c 'import json, sys
try:
    data = json.load(sys.stdin).get("data") or []
    print(data[0]["id"] if data else "")
except Exception:
    print("")' 2>/dev/null || true)"
    [ -n "$model" ] || sleep 1
  done
  printf '[run.sh] Request logs enabled for %s\n' "$model"
  curl -sS -N --fail "$BASE_URL/logz/stream" -H "X-Loom-Model: $model" |
    sed -n 's/^data: //p' |
    grep --line-buffered -E '"event":"request_(begin|stats|end)"' |
    sed -u 's/^/[req] /'
}

if [ "$REQUEST_LOGS" = "1" ]; then
  follow_requests &
  FOLLOWER_PID=$!
  trap cleanup EXIT INT TERM
else
  log "Request logs disabled (REQUEST_LOGS=0)."
fi

serve() {
  cd "$MODEL_DIR"
  uvx --from "hrx-loom[hf]==${HRX_LOOM_VERSION}" --python 3.12 loom-serve \
    --model=./model.json \
    "--preset=${PRESET}" \
    "--device=${DEVICE}" \
    "--memory_bytes=${MEMORY_BYTES}" \
    "--pool_backing=${POOL_BACKING}" \
    "--listen=${HOST}:${PORT}" \
    --heartbeat_ms=1000
}

log "Starting loom-serve on ${HOST}:${PORT} (preset: ${PRESET}, device: ${DEVICE})"
if [ -n "$LOG_FILE" ]; then
  serve 2>&1 | tee -a "$LOG_FILE"
else
  serve 2>&1
fi
