# Rookery

**Run [Hermes](https://nousresearch.com) on a free local LLM — one command, no paid credits.**

Rookery rewires a vanilla Hermes desktop install to use a local model served by
[Ollama](https://ollama.com) (default: Llama 3.1 8B, 128K context) as its main model,
keeping your existing hosted provider as an automatic fallback. Born from a real
"Credit access paused — run /topup" paywall and the desire to never see it again.

## Install (end users)

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/Trvious/rookery/main/install.ps1 | iex
```

That's it. The installer will:

1. Preflight your machine (GPU/VRAM, disk space, winget, Hermes present)
2. Ask where to store model files (recommend a fast NVMe drive — slow storage slows the agent)
3. Install Ollama (official package via winget) if missing
4. Pull the model (`llama3.1:8b`, ~4.9 GB)
5. Back up and rewire the Hermes config (your old model becomes the fallback),
   plus local-model tuning: tool-loop hard-stops, a sane turn budget (50),
   streaming responses, and pre-update config backups
6. Restart the Hermes gateway and run a live verification prompt

## Requirements

- Windows 10/11 with `winget`
- [Hermes desktop](https://nousresearch.com) already installed
- ~8 GB VRAM recommended for the default model (12 GB is comfortable); ~10 GB free disk
- No API keys, no accounts, no payments

## After installing

Open Hermes and **start a NEW session** — existing sessions keep their old per-session
model pin. New sessions use the local model automatically.

## Manual install / how it works

See [docs/INSTALL_RUNBOOK.md](docs/INSTALL_RUNBOOK.md) for the full step-by-step,
the error catalog (exact error signatures → causes → fixes), and design notes.
Key facts:

- Hermes config lives at `%LOCALAPPDATA%\hermes\config.yaml`
- Local provider is `provider: ollama` with `base_url: http://localhost:11434/v1`
  (**both** `model.base_url` and `providers.ollama.base_url` need the `/v1`)
- Hermes requires models with a **≥64K context window** — that's why the default
  is Llama 3.1 8B (128K native) and not a 32K model

## Uninstall / rollback

```powershell
irm https://raw.githubusercontent.com/Trvious/rookery/main/uninstall.ps1 | iex
```

Restores your original Hermes config from the backup the installer made. Ollama and
downloaded models are left in place (remove with `winget uninstall Ollama.Ollama`).

## Roadmap

- Model Library: pick/swap models, relocate model storage
- Linux/macOS support
- Packaged one-click installer

## Credit & license

Created by **Trvious**. Licensed under the [MIT License](LICENSE) — you can use,
modify, and redistribute this freely, but the copyright notice must stay intact.
Contributions welcome via issues and pull requests.
