# Rookery installer — run Hermes on a free local LLM via Ollama.
# https://github.com/Trvious/rookery  (MIT License)
# Usage:  irm https://raw.githubusercontent.com/Trvious/rookery/main/install.ps1 | iex
#         or:  .\install.ps1 [-Model llama3.1:8b] [-ModelDir D:\ollama-models] [-Yes]

[CmdletBinding()]
param(
    [string]$Model = "llama3.1:8b",
    [string]$ModelDir = "",
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
$LogFile = Join-Path $env:TEMP "rookery-install.log"

function Log($msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $msg
    Write-Host $line
    Add-Content -Path $LogFile -Value $line -ErrorAction SilentlyContinue
}
function Fail($msg) {
    Log "ERROR: $msg"
    Log "Full log: $LogFile"
    throw $msg
}

Log "=== Rookery installer starting (model: $Model) ==="

# ---------- Step 1: Preflight ----------
Log "Step 1/6: Preflight checks"

$HermesHome = Join-Path $env:LOCALAPPDATA "hermes"
$HermesConfig = Join-Path $HermesHome "config.yaml"
$HermesExe = Join-Path $HermesHome "bin\hermes.exe"
if (-not (Test-Path $HermesConfig)) {
    Fail "Hermes config not found at $HermesConfig. Install the Hermes desktop app first, run it once, then re-run Rookery."
}
Log "  Hermes found: $HermesHome"

$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not $winget) { Fail "winget not found. Install 'App Installer' from the Microsoft Store, then re-run." }
Log "  winget: OK"

$freeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
if ($freeGB -lt 10) { Fail "Only ${freeGB} GB free on C:. Need ~10 GB (Ollama + model)." }
Log "  Free disk (C:): ${freeGB} GB"

$smi = "$env:SystemRoot\System32\nvidia-smi.exe"
if (Test-Path $smi) {
    $gpu = (& $smi --query-gpu=name,memory.total --format=csv,noheader 2>$null)
    Log "  GPU: $gpu"
    if ($gpu -match '(\d+)\s*MiB' -and [int]$Matches[1] -lt 7000) {
        Log "  WARNING: <7 GB VRAM detected. $Model may partially run on CPU (slower)."
    }
} else {
    Log "  WARNING: nvidia-smi not found. No NVIDIA GPU? Model will run on CPU (much slower)."
}

# ---------- Step 2: Model storage location ----------
Log "Step 2/6: Model storage location"
$defaultDir = Join-Path $env:USERPROFILE ".ollama"
if (-not $ModelDir -and -not $Yes) {
    Write-Host ""
    Write-Host "Where should large model files be stored? (several GB each)"
    Write-Host "RECOMMENDATION: use your FASTEST drive (NVMe SSD). Slow storage (HDD/SATA/USB)"
    Write-Host "slows model loading and will bottleneck the agent."
    Write-Host ""
    $answer = Read-Host "Storage folder [Enter = default: $defaultDir]"
    if ($answer.Trim()) { $ModelDir = $answer.Trim() }
}
if ($ModelDir) {
    New-Item -ItemType Directory -Force -Path $ModelDir | Out-Null
    [Environment]::SetEnvironmentVariable("OLLAMA_MODELS", $ModelDir, "User")
    $env:OLLAMA_MODELS = $ModelDir
    Log "  OLLAMA_MODELS set to $ModelDir"
} else {
    Log "  Using default model store: $defaultDir"
}

# ---------- Step 3: Install Ollama ----------
Log "Step 3/6: Ollama"
$OllamaExe = Join-Path $env:LOCALAPPDATA "Programs\Ollama\ollama.exe"
if (-not (Test-Path $OllamaExe)) {
    Log "  Installing Ollama via winget (official package, ~700 MB download)..."
    winget install --id Ollama.Ollama --silent --accept-source-agreements --accept-package-agreements --disable-interactivity
    if (-not (Test-Path $OllamaExe)) { Fail "Ollama install did not produce $OllamaExe. See winget output above." }
} else { Log "  Ollama already installed" }

# Ensure daemon is listening on 11434 (start explicitly; bare `ollama` opens an interactive app)
$listening = Get-NetTCPConnection -LocalPort 11434 -State Listen -ErrorAction SilentlyContinue
if (-not $listening) {
    Log "  Starting Ollama daemon (ollama serve)..."
    Start-Process -FilePath $OllamaExe -ArgumentList "serve" -WindowStyle Hidden
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        if (Get-NetTCPConnection -LocalPort 11434 -State Listen -ErrorAction SilentlyContinue) { break }
    }
    if (-not (Get-NetTCPConnection -LocalPort 11434 -State Listen -ErrorAction SilentlyContinue)) {
        Fail "Ollama daemon did not start on port 11434 within 30s."
    }
}
Log "  Ollama daemon: listening on 11434"

# ---------- Step 4: Pull + smoke-test the model ----------
Log "Step 4/6: Pulling $Model (skips if already present; ~5 GB, may take a while)"
& $OllamaExe pull $Model
if ($LASTEXITCODE -ne 0) { Fail "ollama pull $Model failed (exit $LASTEXITCODE)." }

Log "  Smoke-testing $Model via OpenAI-compatible endpoint..."
$body = @{ model = $Model; stream = $false
           messages = @(@{ role = "user"; content = "Reply with exactly: ROOKERY_OK" }) } | ConvertTo-Json -Depth 5
$resp = Invoke-RestMethod -Uri "http://localhost:11434/v1/chat/completions" -Method Post `
        -ContentType "application/json" -Body $body -TimeoutSec 300
$text = $resp.choices[0].message.content
if (-not $text) { Fail "Model returned no content from /v1/chat/completions." }
Log "  Model responded: $($text.Substring(0, [Math]::Min(60, $text.Length)))"

# ---------- Step 5: Rewire Hermes config ----------
Log "Step 5/6: Rewiring Hermes config (backup first)"
$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$backup = "$HermesConfig.rookery-backup-$stamp"
Copy-Item $HermesConfig $backup -Force
Log "  Backup: $backup"

$cfg = [System.IO.File]::ReadAllText($HermesConfig)

# Capture the current default model/provider to preserve as fallback.
$oldModel = ""; $oldProvider = ""
if ($cfg -match "(?ms)^model:\s*\r?\n(?<body>(?:[ \t]+\S.*\r?\n?)+)") {
    $mbody = $Matches['body']
    if ($mbody -match "default:\s*(\S+)")  { $oldModel = $Matches[1] }
    if ($mbody -match "provider:\s*(\S+)") { $oldProvider = $Matches[1] }
}
Log "  Current main model: $oldProvider / $oldModel"
if ($oldModel -eq $Model) { Log "  Already set to $Model - continuing (idempotent)." }

# Build replacement blocks. Both base_urls MUST include /v1 (see error catalog E3).
$nl = "`r`n"
$newModelBlock = "model:$nl  default: $Model$nl  provider: ollama$nl  base_url: http://localhost:11434/v1$nl"
$provBlock = "providers:$nl  ollama:$nl    base_url: http://localhost:11434/v1$nl"
$fbBlock = ""
if ($oldModel -and $oldProvider -and $oldProvider -ne "ollama") {
    $fbBlock = "fallback_model:$nl  provider: $oldProvider$nl  model: $oldModel$nl"
    Log "  Previous model kept as fallback_model."
}

# Replace the model: block; add/replace providers.ollama and fallback_model.
$cfg = [regex]::Replace($cfg, "(?ms)^model:\s*\r?\n(?:[ \t]+\S.*\r?\n?)+", { param($m) $newModelBlock })
if ($cfg -match "(?ms)^providers:\s*\r?\n") {
    # providers: exists - ensure ollama entry (append under it if missing, else fix base_url)
    if ($cfg -match "(?ms)^providers:.*?ollama:") {
        $cfg = [regex]::Replace($cfg, "(?m)^(\s+base_url:\s*http://(?:localhost|127\.0\.0\.1):11434)/?v?1?\s*$", '$1/v1')
    } else {
        $cfg = [regex]::Replace($cfg, "(?m)^providers:\s*$", "providers:$nl  ollama:$nl    base_url: http://localhost:11434/v1")
    }
} else {
    # no providers: section at all - append one (top-level YAML key order doesn't matter)
    $cfg = $cfg.TrimEnd() + $nl + $provBlock
}
if ($fbBlock -and $cfg -notmatch "(?m)^fallback_model:") { $cfg = $cfg.TrimEnd() + $nl + $fbBlock }

# Local-model tuning (idempotent): small models need hard loop-stops, a shorter turn
# budget, streaming for perceived latency, and backups before Hermes self-updates.
$cfg = $cfg.Replace('hard_stop_enabled: false', 'hard_stop_enabled: true')
$cfg = [regex]::Replace($cfg, '(?m)^(\s*max_turns:\s*)\d+\s*$', '${1}50')
$cfg = [regex]::Replace($cfg, '(?ms)^streaming:(\s*\r?\n\s*)enabled:\s*false', 'streaming:${1}enabled: true')
$cfg = $cfg.Replace('pre_update_backup: false', 'pre_update_backup: true')
# Non-thinking local models reject reasoning params with HTTP 400 ("does not support
# thinking"), which silently triggers paid-fallback failover. Disable reasoning effort.
# (If you later run a thinking-capable local model, set agent.reasoning_effort back.)
$cfg = [regex]::Replace($cfg, '(?m)^(\s*reasoning_effort:\s*)(high|medium|low|xhigh|max|ultra|minimal)\s*$', '${1}none')
# Never let auxiliary tasks (titles, summaries) silently engage a PAID fallback lane.
if ($cfg -notmatch '(?m)^auxiliary:') { $cfg = $cfg.TrimEnd() + $nl + "auxiliary:$nl  free_only: true$nl" }
Log "  Local-model tuning applied (loop hard-stop ON, max_turns 50, streaming ON, pre-update backup ON, reasoning OFF, aux free-only)"

$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($HermesConfig, $cfg, $utf8)
Log "  config.yaml updated"

# ---------- Step 6: Restart gateway + verify ----------
Log "Step 6/6: Restarting Hermes gateway + live verification"
if (Test-Path $HermesExe) {
    & $HermesExe gateway restart 2>&1 | ForEach-Object { Log "  gateway: $_" }
    Start-Sleep -Seconds 5
    $reply = & $HermesExe -z "Reply with exactly the token ROOKERY_LIVE and nothing else." 2>&1 | Out-String
    Log "  Hermes replied: $($reply.Trim().Substring(0, [Math]::Min(80, $reply.Trim().Length)))"
    if ($reply -match "Billing|credits|topup|context window") {
        Log "  WARNING: reply looks like an error. See docs/INSTALL_RUNBOOK.md error catalog."
    } else {
        Log "  VERIFICATION PASSED - Hermes is running on the local model."
    }
} else {
    Log "  NOTE: $HermesExe not found - config updated; restart Hermes manually."
}

Write-Host ""
Log "=== Rookery install complete ==="
Log "Open Hermes and START A NEW SESSION (old sessions keep their old model pin)."
Log "Rollback: copy $backup over $HermesConfig and run 'hermes gateway restart'."
