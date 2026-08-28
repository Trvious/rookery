# Rookery — Hermes Local-LLM Install Runbook

> Seed for Rookery's packaged installer. Goal: make **vanilla Hermes** run on a **free local LLM**
> as the MAIN model, keeping the paid Nous/Opus entry as fallback.
> Log format per step: preflight/command → exact path/config edited → verify result → error + fix.

- **Machine:** Windows, user `Viril` | **Run date:** 2026-08-27 | **Operator:** Cowork (Desktop Commander)
- **Status: ✅ COMPLETE.** Hermes runs free-local end-to-end on `llama3.1:8b` via Ollama.
  One user-facing note: existing desktop sessions stay pinned to their old model — start a NEW session.

---

## Final working configuration

**File:** `C:\Users\Viril\AppData\Local\hermes\config.yaml`
```yaml
model:
  default: llama3.1:8b
  provider: ollama
  base_url: http://localhost:11434/v1
providers:
  ollama:
    base_url: http://localhost:11434/v1     # MUST include /v1 — see Error Catalog E3
fallback_model:
  provider: nous
  model: anthropic/claude-opus-5
```
Verify (final): `hermes -z "What model are you? ..."` → clean reply, EXIT=0, `ollama ps` shows
`llama3.1:8b ... 100% GPU`. No paywall, no billing error. `hermes status` → `Model: llama3.1:8b`.

---

## Environment / Prerequisites (verified)

| Prereq | Result |
|---|---|
| GPU / driver | RTX 5070 Ti Laptop 12 GB / NVIDIA 610.62 (`nvidia-smi`) |
| RAM / free disk | 31.4 GB / 690.8 GB (C:) |
| winget | present; `Ollama.Ollama 0.33.1` in repo |
| Ollama | was NOT pre-installed → installed 0.33.1 via winget; daemon `127.0.0.1:11434` |
| Models | `llama3.1:8b` (4.9 GB, 128K ctx — ACTIVE) + `qwen2.5:7b-instruct` (4.7 GB, 32K — kept, unused) |
| Hermes | `C:\Users\Viril\AppData\Local\hermes\` (v0.20.5); config = `config.yaml`; control via `hermes gateway restart/status`; test via `hermes -z "<prompt>" [-m <model>]` |
| Backups | `C:\AI\_hermes_config_backup.yaml` (original) + staged snapshots `_hermes_config_pre*.yaml` |

## Model decision record
- Target was Qwen2.5-7B-Instruct → **rejected**: 32K native context < Hermes hard floor `MINIMUM_CONTEXT_LENGTH = 64_000`
  (`agent/model_metadata.py`; enforced `agent/agent_init.py`). `model.context_length` pin is IGNORED for the ollama
  runtime (re-probes `/api/show`; only provider `lmstudio` may pin below floor).
- **Chosen: `llama3.1:8b`** — 128K native (Hermes cached `131,072`), agentic/tool-calling, 4.9 GB fits 12 GB VRAM.
- Alt (not used): Modelfile `FROM qwen2.5:7b-instruct` + `PARAMETER num_ctx 65536` → `ollama create` (quality degrades >32K).

---

## Installer sequence (single pass, NO reboot — all headless)

1. **Preflight:** GPU/VRAM (`nvidia-smi`), RAM, free disk, winget present, port 11434 free.
2. **⚠ ASK USER: model storage location** (REQUIREMENT from user, 2026-08-27):
   - Prompt where to store large model files (`OLLAMA_MODELS` env var; default `%USERPROFILE%\.ollama`).
   - Recommend the FASTEST drive (NVMe SSD). Warn: slow storage (HDD/SATA/USB) slows model load and
     will bottleneck the agent. Feeds the future Model Library feature.
   - This run: default C: location (per user).
3. **Install Ollama:** `winget install --id Ollama.Ollama --silent --accept-source-agreements --accept-package-agreements --disable-interactivity`
   (official GitHub release, hash-verified; installs to `%LOCALAPPDATA%\Programs\Ollama`; auto-starts daemon; do NOT launch the GUI first-run window — cosmetic only).
4. **Pull model:** `ollama pull llama3.1:8b` → verify `ollama list`.
5. **Smoke-test Ollama:** POST `http://localhost:11434/v1/chat/completions` → expect reply; GET `/api/tags` lists model.
6. **Write Hermes config** (block above; back up original first). Both base_urls WITH `/v1`.
7. **Restart gateway:** `hermes gateway restart` → expect "drained cleanly" + "started".
8. **Verify gate:** `hermes -z "<canary prompt>"` → EXIT=0 + sane text + `ollama ps` shows model loaded.
9. **Upgrade-only note:** existing desktop sessions keep their per-session model pin (e.g. Opus) → instruct
   "start a new session". Fresh installs unaffected (no sessions exist).

---

## Error catalog (signature → cause → fix)

- **E1** `ollama : The term 'ollama' is not recognized` → not installed / PATH stale in current shell →
  install via winget; call `%LOCALAPPDATA%\Programs\Ollama\ollama.exe` by full path.
- **E2** `agent failed: Model <m> has a context window of 32,768 ... below the minimum 64,000` →
  model native ctx < Hermes floor; config pin ignored for ollama → use ≥64K model (llama3.1:8b) or
  Modelfile `num_ctx` ≥64K; (lmstudio provider is the only pin exception).
- **E3** `API call failed after 3 retries: HTTP 404: 404 page not found` → Hermes chat call hit Ollama
  WITHOUT `/v1` path — happens when `providers.ollama.base_url` lacks `/v1` (Hermes prefers it over
  `model.base_url` for the runtime call; it strips `/v1` itself for native `/api/*` probes) →
  set `providers.ollama.base_url: http://localhost:11434/v1`.
- **E4** `Billing or credits exhausted: HTTP 404: Model 'anthropic/claude-opus-5' requires available credits`
  (while main model is local!) → RED HERRING: primary call failed (see E3), Hermes failed over to
  `fallback_model` (Nous, $0 credits), and the terminal error reports the FALLBACK's failure, masking
  the primary's. Diagnostic trick: temporarily comment out `fallback_model` to surface the raw primary error.
- **E5** Desktop app still shows "Credit access paused" after config change → per-SESSION model pin
  (session was switched to Opus earlier; composer shows "Opus 5 · High") → start a NEW session
  (config default applies) or switch model in that session's picker. App relaunch does NOT clear it.
- **E6** `hermes -z ... -s <name>` → `Unknown skill(s)` → `-s` = skills in oneshot mode, not session.
- **E7** `--verbose` on `hermes -z` → unrecognized. Available: `-m MODEL --provider --reasoning -t --resume --continue --skills --yolo` etc.

## Troubleshooter notes
- `hermes status` = fast wiring check (shows Model/Provider actually resolved from config).
- `agent.log` (`...\hermes\logs\`): `Cached context length <model>@<url> -> N tokens` proves model+ctx resolution.
- `ollama ps` right after a test = ground truth for "did the request actually hit local" (model stays loaded ~5 min).
- PowerShell one-liners via `-Command` mangle `$vars` — write .ps1 files and run `-File` (systemic on this setup).
- Keep `fallback_model` present in the final config, but know it masks primary errors during debugging (E4).
