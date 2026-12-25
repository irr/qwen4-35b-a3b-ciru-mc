# Qwen4-35B-A3B-Ciru-MASTERCLASS — local runner

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-blue.svg)](LICENSE)

One-command local server for [`ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS`](https://huggingface.co/ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS), a Wave32 G4/G3 Loom package for AMD Strix Halo with an exact Q8_0 per-layer embedding (PLE) shard, a dedicated MTP draft, and a BF16 vision projector.

`run.sh` downloads the model on first run (resumable) and serves it through the `hrx-loom` runtime on **`0.0.0.0:8000`**, exposing an OpenAI-compatible API. Both the downloader (`hf`) and the runtime (`loom-serve`) are run through [`uvx`](https://docs.astral.sh/uv/), so nothing is installed globally.

> This is a **Loom package**, not a plain GGUF — `llama.cpp` cannot run it. It ships GGUF weights plus Loom programs that `loom-serve` executes.

> **Security:** `loom-serve` has no built-in authentication. `run.sh` binds to `0.0.0.0`, so the API is reachable from your network. Use `HOST=127.0.0.1` or a firewall/tunnel if that is not intended.

## Requirements

| Requirement | Details |
| --- | --- |
| OS / CPU | Linux x86-64 |
| glibc | ≥ 2.39 (e.g. Ubuntu 24.04 LTS) |
| Python | ≥ 3.12 |
| GPU | AMD Strix Halo (gfx1151 / Radeon 8060S) |
| Memory | ~128 GB unified memory recommended (default budget: 110 GB) |
| Disk | ~40 GB free for the model package |
| Tools | `uv` / `uvx`; `curl` (optional, for request telemetry) |

Install `uv` if needed:

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

## Quick start

```bash
./run.sh
```

First run downloads `ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS` into `./qwen4-masterclass` (~40 GB), verifies the expected files are present, then starts the server. Subsequent runs detect the completed download and start immediately.

On startup `loom-serve` may prepare/compile the package; the model appears in `/v1/models` once ready. Press <kbd>Ctrl</kbd>+<kbd>C</kbd> to stop — the request-telemetry follower is stopped automatically.

Test the API:

```bash
curl -sS http://127.0.0.1:8000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "Qwen4-35B-A3B-Ciru-MASTERCLASS",
    "messages": [{"role": "user", "content": "Explain why the sky is blue in one paragraph."}]
  }'
```

Streaming works with the usual OpenAI-compatible flag:

```bash
curl -N http://127.0.0.1:8000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "Qwen4-35B-A3B-Ciru-MASTERCLASS",
    "messages": [{"role": "user", "content": "Count to five."}],
    "stream": true
  }'
```

Readiness, deployments and telemetry:

```bash
curl -sS http://127.0.0.1:8000/healthz
curl -sS http://127.0.0.1:8000/readyz
curl -sS http://127.0.0.1:8000/v1/models
curl -sS http://127.0.0.1:8000/v1/status
# live dashboard: http://127.0.0.1:8000/dashboard/
```

## Configuration

All settings are environment variables; defaults follow the model card unless noted.

| Variable | Default | Description |
| --- | --- | --- |
| `HOST` | `0.0.0.0` | Bind address |
| `PORT` | `8000` | Bind port |
| `MODEL_DIR` | `./qwen4-masterclass` | Where the package is downloaded/stored |
| `PRESET` | `vision-mtp-1m-c8` | Loom preset passed to `loom-serve` (see below) |
| `MEMORY_BYTES` | `110000000000` | Elastic memory budget (~110 GB) |
| `POOL_BACKING` | `elastic` | `elastic` or `fixed` |
| `DEVICE` | `amdgpu://?completion_spin_ns=4294967295` | Loom device URI |
| `HRX_LOOM_VERSION` | `0.3.0` | `hrx-loom` version to run via `uvx` |
| `FORCE_DOWNLOAD` | `0` | Set to `1` to re-run the download check |
| `MODEL_REPO` | `ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS` | Hugging Face repo to download |
| `LOG_FILE` | *(unset)* | Optional: persist server stdout/stderr to a file |
| `REQUEST_LOGS` | `1` | Print request telemetry to stdout (`0` disables) |
| `BASE_URL` | `http://127.0.0.1:$PORT` | Server URL used for telemetry |

Examples:

```bash
# Different port / bind interface
PORT=8080 HOST=127.0.0.1 ./run.sh

# Store the model on a larger disk
MODEL_DIR=/data/models/qwen4-masterclass ./run.sh

# Serve a smaller-context preset
PRESET=vision-mtp-256k ./run.sh

# Re-check / repair a previous download
FORCE_DOWNLOAD=1 ./run.sh

# Also persist server stdout/stderr to a file
LOG_FILE=/var/log/qwen4.log ./run.sh
```

### Presets

The package ships several execution presets. `run.sh` defaults to the model card's `vision-mtp-1m-c8`; override it with `PRESET`:

| Preset | Context / request | Rows | Prefill chunk | Max output |
| --- | ---: | ---: | ---: | ---: |
| `vision-mtp-1m-c8` *(default)* | 1,048,576 | 8 | 16,384 | 131,072 |
| `vision-mtp` | 1,048,576 | 4 | 4,096 | 65,536 |
| `vision-mtp-512k` | 524,288 | 4 | 4,096 | 65,536 |
| `vision-mtp-256k` | 262,144 | 8 | 16,384 | 65,536 |
| `vision-mtp-128k` | 131,072 | 4 | 4,096 | 65,536 |
| `vision-mtp-32k` | 32,768 | 4 | 4,096 | 16,384 |
| `he-fast-c32` | 65,536 | 32 | 4,096 | 16,384 |
| `he-fast-c64` | 131,072 | 64 | 4,096 | 16,384 |

All presets use MTP draft depth 3. Lower-context and lower-row presets generally need a smaller `MEMORY_BYTES` budget; raise or lower it to match your workload and available unified memory.

## Logs

`run.sh` prints **only `request_*` events** to stdout, prefixed with `[req]`. No log directory or log file is created:

```
[run.sh] Request logs enabled for Qwen4-35B-A3B-Ciru-MASTERCLASS
[req] {"event":"request_begin","request":1,...}
[req] {"event":"request_stats","request":1,...}
[req] {"event":"request_end","request":1,"outcome":"completed",...}
```

`loom-serve` has **no HTTP access log** and only writes lifecycle events to stdout (e.g. `{"event":"ready",…}`), so ordinary requests produce no server stdout output. The `[req]` lines come from its model-scoped telemetry stream `/logz/stream`; only `request_begin`, `request_stats` and `request_end` are shown.

Disable the telemetry follower with `REQUEST_LOGS=0 ./run.sh`. The follower uses `curl`; if `curl` is unavailable it is disabled automatically. If you want a log file, redirect the whole output yourself (or use `LOG_FILE` for server output only):

```bash
./run.sh > server.out 2>&1          # everything: server output + [req] lines
LOG_FILE=/var/log/qwen4.log ./run.sh # only loom-serve stdout/stderr
```

Other ways to inspect activity:

```bash
curl -sS http://127.0.0.1:8000/v1/requests -H 'X-Loom-Model: Qwen4-35B-A3B-Ciru-MASTERCLASS'
curl -sS http://127.0.0.1:8000/metrics
curl -N http://127.0.0.1:8000/logz/stream -H 'X-Loom-Model: Qwen4-35B-A3B-Ciru-MASTERCLASS'
# live dashboard: http://127.0.0.1:8000/dashboard/
```

## What `run.sh` does

1. Checks for `uvx` and Python ≥ 3.12, warns if glibc is older than 2.39, and disables request telemetry if `curl` is missing.
2. If the model is missing (or `FORCE_DOWNLOAD=1`), warns about low disk space and runs:
   `uvx --from 'huggingface_hub>=0.34' hf download ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS --local-dir ./qwen4-masterclass`
   Downloads resume automatically if interrupted.
3. Verifies `model.json`, `tokenizer.json`, both weight shards (`winner-v5e-core-00001-of-00002.gguf`, `ple-00002-of-00002.gguf`), the MTP draft and the vision projector exist, then writes a `.download-complete` marker.
4. Starts `uvx --from 'hrx-loom[hf]==0.3.0' loom-serve --model=./model.json --preset=vision-mtp-1m-c8 --device=… --memory_bytes=… --listen=0.0.0.0:8000`; its output goes to the console (persist with `LOG_FILE=<path>`).
5. In parallel, waits for the model to register and follows `/logz/stream`, printing only `request_*` events as `[req]` (`REQUEST_LOGS=0` disables).

The default `vision-mtp-1m-c8` preset configures up to 1,048,576 context tokens per request, 8 rows, 16,384-token prefill chunks, a 131,072-token output ceiling, and 3-token MTP draft depth.

## Troubleshooting

- **`uvx: command not found`** — install `uv` (see above) and restart the shell.
- **`glibc` too old** — the prebuilt Loom wheel requires glibc ≥ 2.39; use Ubuntu 24.04+ or a newer distro.
- **Out of memory / device errors** — confirm the AMD GPU is visible and lower `MEMORY_BYTES` (or pick a smaller `PRESET`) if other workloads share unified memory.
- **Port already in use** — start with `PORT=8001 ./run.sh`.
- **No `[req]` lines** — `curl` must be installed and `REQUEST_LOGS` must not be `0`; the model must also be registered (`curl /v1/models`).
- **Model not ready yet** — first startup prepares/compiles the package; follow progress with `curl /v1/status`. Later starts reuse the compiled artifacts.
- **Interrupted download** — just rerun `./run.sh`; `hf download` resumes. Use `FORCE_DOWNLOAD=1` to force a re-check.
- **Free disk** — deleting `qwen4-masterclass/` reclaims the ~40 GB; the next run downloads it again.

## Files

| Path | Purpose |
| --- | --- |
| `run.sh` | Download (if needed) and start the server |
| `.gitignore` | Keeps the model package, weights and caches out of git |
| `qwen4-masterclass/` | Downloaded model package (git-ignored) |

## Model License

The model is released under **Apache-2.0**. See the [model card](https://huggingface.co/ciruai/Qwen4-35B-A3B-Ciru-MASTERCLASS) for details and benchmark results.

## License

Released under the **MIT + NO CLAUDE License (`MITNC-1.0`, `LicenseRef-MITNC-1.0`)** — see [`LICENSE`](LICENSE). Permissive MIT-style rights (use, copy, modify, merge, publish, distribute, sublicense, and/or sell, including commercial and research use) are granted to everyone except Excluded Parties as defined in Section 2 of [`LICENSE`](LICENSE).
