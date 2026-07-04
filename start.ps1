$ErrorActionPreference = "Stop"
try {
    chcp.com 65001 > $null
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigDir = Join-Path $env:APPDATA "RepoPilotBridge"
$RuntimeDir = Join-Path $env:LOCALAPPDATA "RepoPilotBridge"
$ReposFile = Join-Path $ConfigDir "repos.json"
$LogsDir = Join-Path $RuntimeDir "logs"
$TunnelLog = Join-Path $LogsDir "cloudflared.log"
$ServerLog = Join-Path $LogsDir "repo-tools.jsonl"
$RunsDir = Join-Path $RuntimeDir "runs"
$PythonExe = Join-Path $RuntimeDir ".venv\Scripts\python.exe"
$ServerDir = Join-Path $Root "server"

New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
New-Item -ItemType Directory -Force -Path $LogsDir | Out-Null
New-Item -ItemType Directory -Force -Path $RunsDir | Out-Null

function Ask-Yes($text, $defaultYes = $true) {
    $suffix = if ($defaultYes) { "Y/n" } else { "y/N" }
    $answer = Read-Host "$text [$suffix]"
    if (!$answer) { return $defaultYes }
    return $answer -match "^[Yy]"
}

function Refresh-Path {
    $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [Environment]::GetEnvironmentVariable("Path", "User")
    $extra = @(
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links",
        "$env:LOCALAPPDATA\Microsoft\WindowsApps"
    ) -join ";"
    $env:Path = "$machine;$user;$extra"
}

function Find-Cloudflared {
    Refresh-Path
    $cmd = Get-Command cloudflared.exe -ErrorAction SilentlyContinue
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    $cmd = Get-Command cloudflared -ErrorAction SilentlyContinue
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    $known = @(
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links\cloudflared.exe",
        "$env:LOCALAPPDATA\Microsoft\WindowsApps\cloudflared.exe",
        "$env:ProgramFiles\Cloudflare\cloudflared.exe"
    )
    foreach ($p in $known) { if (Test-Path $p) { return $p } }
    throw "cloudflared not found. Run install.ps1 again or restart PowerShell."
}

function Ensure-Installed {
    $missing = @()
    if (!(Test-Path $PythonExe)) { $missing += "Python runtime / virtualenv RepoPilot" }
    if (!(Get-Command git -ErrorAction SilentlyContinue)) { $missing += "Git" }
    try { Find-Cloudflared | Out-Null } catch { $missing += "cloudflared" }

    if ($missing.Count -gt 0) {
        Write-Host "Missing components:" -ForegroundColor Yellow
        foreach ($m in $missing) { Write-Host " - $m" }
        if (Ask-Yes "Run install.ps1 now?" $true) {
            powershell -ExecutionPolicy Bypass -File (Join-Path $Root "install.ps1")
        } else { throw "Setup canceled." }
    }
}

function Load-Repos {
    if (!(Test-Path $ReposFile)) { "[]" | Set-Content $ReposFile -Encoding UTF8 }
    $raw = Get-Content $ReposFile -Raw
    if (!$raw) { return @() }
    try {
        $items = $raw | ConvertFrom-Json
        if ($null -eq $items) { return @() }
        return @($items)
    } catch { return @() }
}

function Save-Repo($path) {
    $path = (Resolve-Path -LiteralPath $path).Path
    $repos = @(Load-Repos)
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($r in $repos) {
        if ($r -and (Test-Path -LiteralPath $r)) {
            if (!$list.Contains([string]$r)) { $list.Add([string]$r) }
        }
    }
    if (!$list.Contains($path)) { $list.Add($path) }
    $list | ConvertTo-Json | Set-Content $ReposFile -Encoding UTF8
}

function Ensure-GitRepo($path) {
    $path = $path.Trim().Trim([char]34)
    if (!(Test-Path -LiteralPath $path)) {
        throw "Folder not found: $path"
    }

    $path = (Resolve-Path -LiteralPath $path).Path
    if (Test-Path -LiteralPath (Join-Path $path ".git")) {
        return $path
    }

    Write-Host ""
    Write-Host "There is no Git repository in this folder: $path" -ForegroundColor Yellow
    Write-Host "RepoPilot uses Git for diffs, branches, and secure commits."
    if (!(Ask-Yes "Initialize Git in this folder now?" $true)) {
        throw "Folder is not a Git repository: $path"
    }

    & git -C $path init | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to execute git init in folder: $path" }

    & git -C $path config user.email "repopilot@example.local" | Out-Null
    & git -C $path config user.name "RepoPilot Bridge" | Out-Null
    & git -C $path commit --allow-empty -m "chore: initialize repository for RepoPilot" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create starting empty commit in: $path" }

    Write-Host "Git repository initialized successfully." -ForegroundColor Green
    return $path
}

function Stop-Old {
    Get-CimInstance Win32_Process | Where-Object {
        $_.CommandLine -like "*repo_tools:app*" -or $_.CommandLine -like "*cloudflared*8787*"
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Get-Branch($repo) { return (& git -C $repo branch --show-current).Trim() }

function Escape-PsSingleQuoted($value) {
    return ([string]$value).Replace("'", "''")
}

function Wait-LocalApi($apiKey) {
    $headers = @{ "X-API-Key" = $apiKey }
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:8787/health" -Headers $headers -TimeoutSec 3
            if ($response.StatusCode -eq 200) { return $true }
        } catch {}
    }
    return $false
}

function New-Branch($repo, $prefix) {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $branch = "promptql/$prefix-$stamp"
    & git -C $repo switch -c $branch
    if ($LASTEXITCODE -ne 0) { throw "Failed to create branch $branch" }
    return $branch
}

function Header {
    Clear-Host
    Write-Host ""
    Write-Host "RepoPilot Bridge" -ForegroundColor Cyan
    Write-Host "----------------------------------------" -ForegroundColor DarkCyan
    Write-Host ""
}

Ensure-Installed

Header
Write-Host "Mode:" -ForegroundColor Cyan
Write-Host "  1. Safe Review             read-only"
Write-Host "  2. Autopilot               new branch promptql/*, code + tests + commit"
Write-Host "  3. Continue Session        continue current promptql/* branch"
Write-Host "  4. Full Mode               extended mode within the repository"
Write-Host "  5. Run Doctor Check"
Write-Host "  6. Stop Servers"
Write-Host ""
$modeChoice = Read-Host "Select option"

if ($modeChoice -eq "5") { powershell -ExecutionPolicy Bypass -File (Join-Path $Root "doctor.ps1"); exit }
if ($modeChoice -eq "6") { Stop-Old; Write-Host "Servers stopped." -ForegroundColor Green; exit }

$repos = @(Load-Repos)

Header
Write-Host "Repositories / Projects:" -ForegroundColor Cyan
for ($i=0; $i -lt $repos.Count; $i++) { Write-Host ("  {0}. {1}" -f ($i+1), $repos[$i]) }
Write-Host ""
Write-Host "  N. Add new project path"
Write-Host ""
$repoChoice = Read-Host "Select option"
$repoChoice = [string]$repoChoice
$typedPath = $repoChoice.Trim().Trim([char]34)

if ($repoChoice -match "^[Nn]$") {
    $repo = Read-Host "Absolute path to project / Git repository"
    $repo = Ensure-GitRepo $repo
    Save-Repo $repo
} elseif ($repoChoice -match "^\d+$") {
    $idx = [int]$repoChoice - 1
    if ($idx -lt 0 -or $idx -ge $repos.Count) { throw "Invalid repository number" }
    $repo = [string]$repos[$idx]
    if (!(Test-Path -LiteralPath $repo)) { throw "Repository no longer exists: $repo" }
    Save-Repo $repo
} elseif ($typedPath -and (Test-Path -LiteralPath $typedPath)) {
    $repo = Ensure-GitRepo $typedPath
    Save-Repo $repo
} else {
    throw "Invalid choice. Enter a number from the list, N to add a project, or the absolute path to the project directory."
}

$sessionTitle = Read-Host "Session name (only for history, not the task for the AI)"
if (!$sessionTitle) { $sessionTitle = "RepoPilot Session" }

$mode = "read_only"
$commitAllowed = "false"
$branch = Get-Branch $repo

switch ($modeChoice) {
    "1" { $mode = "read_only"; $commitAllowed = "false" }
    "2" { $mode = "autopilot"; $commitAllowed = "true"; $branch = New-Branch $repo "autopilot" }
    "3" {
        $mode = "autopilot"; $commitAllowed = "true"
        if (-not $branch.StartsWith("promptql/")) {
            Write-Host "Current branch is not promptql/*: $branch" -ForegroundColor Yellow
            if (!(Ask-Yes "Continue on this branch?" $false)) { exit }
        }
    }
    "4" { $mode = "full"; $commitAllowed = "true"; $branch = New-Branch $repo "full" }
    default { throw "Invalid mode" }
}

$apiKey = (([guid]::NewGuid().ToString("N")) + ([guid]::NewGuid().ToString("N")))
$cf = Find-Cloudflared

Stop-Old

$env:REPO_ROOT = $repo
$env:REPO_TOOLS_API_KEY = $apiKey
$env:REPO_TOOLS_MODE = $mode
$env:REPO_TOOLS_BRANCH = $branch
$env:REPO_TOOLS_SESSION_TITLE = $sessionTitle
$env:REPO_TOOLS_INITIAL_TASK = ""
$env:REPO_TOOLS_COMMIT_ALLOWED = $commitAllowed
$env:REPO_TOOLS_HOME = $RuntimeDir
$env:REPO_TOOLS_LOG_FILE = $ServerLog
$env:REPO_TOOLS_RUNS_DIR = $RunsDir

$ServerDirEsc = Escape-PsSingleQuoted $ServerDir
$PythonExeEsc = Escape-PsSingleQuoted $PythonExe
$CfEsc = Escape-PsSingleQuoted $cf
$TunnelLogEsc = Escape-PsSingleQuoted $TunnelLog

Start-Process powershell -ArgumentList @(
    "-NoExit",
    "-ExecutionPolicy", "Bypass",
    "-Command",
    "`$Host.UI.RawUI.WindowTitle='RepoPilot: server'; `$Host.UI.RawUI.ForegroundColor='Green'; Set-Location -LiteralPath '$ServerDirEsc'; & '$PythonExeEsc' -m uvicorn repo_tools:app --host 127.0.0.1 --port 8787"
)

Write-Host "Waiting for local API..." -ForegroundColor Yellow
if (!(Wait-LocalApi $apiKey)) {
    throw "Local API did not respond within 20 seconds. Check the 'RepoPilot: server' window and the log file: $ServerLog"
}

if (Test-Path $TunnelLog) { Remove-Item $TunnelLog -Force }

Start-Process powershell -ArgumentList @(
    "-NoExit",
    "-ExecutionPolicy", "Bypass",
    "-Command",
    "`$Host.UI.RawUI.WindowTitle='RepoPilot: tunnel'; `$Host.UI.RawUI.ForegroundColor='Cyan'; & '$CfEsc' tunnel --url http://localhost:8787 2>&1 | Tee-Object -FilePath '$TunnelLogEsc'"
)

Write-Host "Waiting for Cloudflare tunnel..." -ForegroundColor Yellow
$tunnelUrl = $null
for ($i=0; $i -lt 80; $i++) {
    Start-Sleep -Seconds 1
    if (Test-Path $TunnelLog) {
        $log = Get-Content $TunnelLog -Raw -ErrorAction SilentlyContinue
        if ($null -ne $log -and $log -ne "") {
            $m = [regex]::Match($log, "https://[a-zA-Z0-9-]+\.trycloudflare\.com")
            if ($m.Success -and $m.Value -ne "https://api.trycloudflare.com") {
                $tunnelUrl = $m.Value
                break
            }
        }
    }
}
if (!$tunnelUrl) { throw "Failed to get tunnel URL. Check the 'RepoPilot: tunnel' window." }

$tunnelHost = ([uri]$tunnelUrl).Host
$providerSuffix = ($tunnelHost -replace "\.trycloudflare\.com$", "") -replace "[^a-zA-Z0-9-]", "-"
$providerId = "repo-tools-$providerSuffix"

$connectPrompt = @"
I have started RepoPilot Bridge.

Create or update a custom API integration.

Important: Use the provider id below. Do not reuse a previous provider id repo-tools if it is linked to a different trycloudflare host.
If you see an error like "URL ... is not allowed" or "Allowed base URLs: ...", it means a previous provider or credential was used. In this case, create a new provider id from the string below and reconnect the key in the secure credential card.

- provider id: $providerId
- protocol: api
- name: $providerId
- base_url: $tunnelUrl
- api_docs_url: $tunnelUrl/openapi.json
- credential type: api_key
- credential header: X-API-Key
- prefix: empty

Do not ask to send the key as a plain message in the chat. Use the secure connection card.

Session:
- mode: $mode
- branch: $branch
- session title: $sessionTitle
- provider id: $providerId
- commitAllowed: $commitAllowed
- pushAllowed: false

Important: The session name is only a label for RepoPilot history. Do not interpret it as a task and do not begin work based on it.

Before beginning:
1. GET /session
2. GET /health
3. GET /git/status

Rules:
- after connection, wait for a separate user message with the real task/requirements;
- if there is no real task/requirements, only verify the connection and ask the user to send the task;
- for large outputs, use capture=file;
- do not create helper scripts for commit/push/check such as commit2.py, push_and_check.py, run_check.py;
- run /git/cleanup-generated before committing;
- use /git/commit for commits;
- never perform git push.
"@

$taskPrompt = @"
Autopilot Task:

First, replace this block with the real task/requirements from the user:

<INSERT WHAT NEEDS TO BE DONE IN THE PROJECT HERE>

RepoPilot session name: $sessionTitle
This name is only for history and returning to the session. Do not execute it as a task if there is no real task description above.

Initially:
1. GET /session
2. GET /git/status
3. GET /git/changed-files

Then work autonomously strictly according to the real task above.

Allowed:
- read and write files in the repository;
- run dev commands;
- run tests/builds;
- clean up generated files via /git/cleanup-generated;
- make a commit via /git/commit if all checks are green.

Forbidden:
- git push;
- helper scripts for orchestration/commit/push/check in the repository;
- reading secrets;
- escaping the repo root.

At the end, display:
- commit hash if there was a commit;
- git status;
- git log -1 --stat;
- task report.
"@

Clear-Host
Write-Host ""
Write-Host "RepoPilot Bridge is ready" -ForegroundColor Green
Write-Host "----------------------------------------" -ForegroundColor DarkGreen
    Write-Host "Repository  : $repo"
    Write-Host "Mode        : $mode"
    Write-Host "Branch      : $branch"
    Write-Host "Session     : $sessionTitle"
    Write-Host "Tunnel URL  : $tunnelUrl"
    Write-Host "Provider ID : $providerId"
Write-Host ""
Write-Host "X-API-Key:" -ForegroundColor Yellow
Write-Host $apiKey -ForegroundColor Yellow
Write-Host ""
Write-Host "CONNECTION PROMPT" -ForegroundColor Cyan
Write-Host $connectPrompt -ForegroundColor Gray
Write-Host ""
Write-Host "TASK TEMPLATE" -ForegroundColor Cyan
Write-Host $taskPrompt -ForegroundColor Gray
Write-Host ""

while ($true) {
    Write-Host ""
    Write-Host "Copy options:"
    Write-Host "  C = connection prompt"
    Write-Host "  T = task template"
    Write-Host "  K = X-API-Key"
    Write-Host "  P = provider id"
    Write-Host "  A = all info"
    Write-Host "  Q = quit"
    $x = Read-Host "Select option"

    if ($x -match "^[Cc]$") { $connectPrompt | Set-Clipboard; Write-Host "Connection prompt copied." -ForegroundColor Green }
    elseif ($x -match "^[Tt]$") { $taskPrompt | Set-Clipboard; Write-Host "Task template copied. Paste your real task instructions before sending to the AI." -ForegroundColor Green }
    elseif ($x -match "^[Kk]$") { $apiKey | Set-Clipboard; Write-Host "Key copied." -ForegroundColor Green }
    elseif ($x -match "^[Pp]$") { $providerId | Set-Clipboard; Write-Host "Provider ID copied." -ForegroundColor Green }
    elseif ($x -match "^[Aa]$") {
        @"
CONNECTION PROMPT:
$connectPrompt

TASK TEMPLATE:
$taskPrompt

X-API-KEY:
$apiKey
"@ | Set-Clipboard
        Write-Host "All copied to clipboard." -ForegroundColor Green
    }
    elseif ($x -match "^[Qq]$") { break }
}

