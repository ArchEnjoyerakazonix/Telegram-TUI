$ErrorActionPreference = "Stop"

# Telegram-TUI — Windows One-Click Installer (PowerShell)
# Usage:
#   irm https://raw.githubusercontent.com/ArchEnjoyerakazonix/Telegram-TUI/main/install.ps1 | iex

$RepoUrl = "git+https://github.com/ArchEnjoyerakazonix/Telegram-TUI.git"

Write-Host "[telegram-tui] Checking tools..." -ForegroundColor Cyan

if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Host "[telegram-tui] Installing Astral 'uv' (automatically manages Python 3.12+ without admin rights)..." -ForegroundColor Yellow
    powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
    $env:Path = "$env:USERPROFILE\.local\bin;$env:Path"
}

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "[warn] Git not found. Trying winget install..." -ForegroundColor Yellow
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
    } else {
        Write-Error "Git is required to clone from GitHub: https://git-scm.com/download/win"
    }
}

Write-Host "[telegram-tui] Installing Telegram-TUI (with Telethon live backend & Python 3.12)..." -ForegroundColor Cyan
uv tool install --python 3.12 --force "telegram-tui-client[live] @ $RepoUrl"

Write-Host ""
Write-Host "[ok] Installed! Run 'telegram-tui' (or 'telegram-tui --mode mock' for offline demo)." -ForegroundColor Green
if (-not (Get-Command mpv -ErrorAction SilentlyContinue)) {
    Write-Host "[note] Optional: install 'mpv' (winget install shinchiro.mpv) for voice/video playback." -ForegroundColor Yellow
}
if (-not (Get-Command chafa -ErrorAction SilentlyContinue)) {
    Write-Host "[note] Optional: install 'chafa' (or run under WSL2) for in-terminal photo previews." -ForegroundColor Yellow
}
