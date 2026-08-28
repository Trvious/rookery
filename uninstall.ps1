# Rookery uninstaller - restores the Hermes config backup made by install.ps1.
# Ollama + models are left in place (remove with: winget uninstall Ollama.Ollama)
$ErrorActionPreference = "Stop"
$HermesHome = Join-Path $env:LOCALAPPDATA "hermes"
$HermesConfig = Join-Path $HermesHome "config.yaml"
$HermesExe = Join-Path $HermesHome "bin\hermes.exe"

$backup = Get-ChildItem "$HermesConfig.rookery-backup-*" -ErrorAction SilentlyContinue |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $backup) { throw "No Rookery backup found next to $HermesConfig. Nothing to restore." }

Write-Host "Restoring $($backup.Name) -> config.yaml"
Copy-Item $backup.FullName $HermesConfig -Force
if (Test-Path $HermesExe) {
    & $HermesExe gateway restart
}
Write-Host "Done. Hermes is back on its previous model configuration."
