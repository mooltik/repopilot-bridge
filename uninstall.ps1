$ErrorActionPreference = "Continue"
try {
    chcp.com 65001 > $null
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

$DesktopBat = Join-Path ([Environment]::GetFolderPath("Desktop")) "RepoPilot Bridge.bat"
$ConfigDir = Join-Path $env:APPDATA "RepoPilotBridge"
$RuntimeDir = Join-Path $env:LOCALAPPDATA "RepoPilotBridge"
$BinDir = Join-Path $RuntimeDir "bin"

Write-Host "Uninstalling RepoPilot Bridge" -ForegroundColor Yellow
Write-Host "This will delete local configurations, runtime files, the repopilot command, and the desktop shortcut."
$answer = Read-Host "Continue? [y/N]"
if ($answer -notmatch "^[Yy]") { exit }

Remove-Item -LiteralPath $DesktopBat -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $RuntimeDir -Recurse -Force -ErrorAction SilentlyContinue

$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if ($userPath) {
    $items = @($userPath -split ";" | Where-Object { $_ -and ($_ -ne $BinDir) })
    [Environment]::SetEnvironmentVariable("Path", ($items -join ";"), "User")
}

Write-Host "Local RepoPilot Bridge files removed successfully." -ForegroundColor Green
Write-Host "Please open a new PowerShell window to refresh the PATH environment variable." -ForegroundColor Yellow
