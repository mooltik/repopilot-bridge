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
$SessionsDir = Join-Path $RuntimeDir "sessions"
$PythonExe = Join-Path $RuntimeDir ".venv\Scripts\python.exe"

function Resolve-ServerDir($root) {
    $candidates = @(
        (Join-Path $root "server"),
        (Join-Path (Join-Path $root "server") "server"),
        $root
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath (Join-Path $candidate "repo_tools.py")) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    throw "repo_tools.py not found. Searched folders: $($candidates -join ', ')"
}

$ServerDir = Resolve-ServerDir $Root

New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
New-Item -ItemType Directory -Force -Path $LogsDir | Out-Null
New-Item -ItemType Directory -Force -Path $SessionsDir | Out-Null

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
        } else { throw "Setup cancelled." }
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
        throw "Folder is not a git repository: $path"
    }

    & git -C $path init | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to run git init in folder: $path" }

    & git -C $path config user.email "repopilot@example.local" | Out-Null
    & git -C $path config user.name "RepoPilot Bridge" | Out-Null
    & git -C $path commit --allow-empty -m "chore: initialize repository for RepoPilot" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to create initial empty commit in: $path" }

    Write-Host "Git repository initialized." -ForegroundColor Green
    return $path
}

function Get-Branch($repo) { return (& git -C $repo branch --show-current).Trim() }

function Get-FreeLocalPort {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    } finally {
        $listener.Stop()
    }
}

function Wait-LocalApi($apiKey, $port) {
    $headers = @{ "X-API-Key" = $apiKey }
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$port/health" -Headers $headers -TimeoutSec 3
            if ($response.StatusCode -eq 200) { return $true }
        } catch {}
    }
    return $false
}

function Get-LogTailText($paths, $tail = 80) {
    $chunks = @()
    foreach ($path in @($paths)) {
        if (Test-Path -LiteralPath $path) {
            $lines = @(Get-Content -LiteralPath $path -Tail $tail -ErrorAction SilentlyContinue)
            if ($lines.Count -gt 0) {
                $chunks += "---- $path"
                $chunks += $lines
            }
        }
    }
    if ($chunks.Count -eq 0) { return "" }
    return [string]::Join([Environment]::NewLine, $chunks)
}

function Wait-ServerPidFile($pidFile, $runnerPid, $logPaths) {
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-Path -LiteralPath $pidFile) {
            $raw = (Get-Content -LiteralPath $pidFile -Raw -ErrorAction SilentlyContinue).Trim()
            if ($raw -match "^\d+$") { return [int]$raw }
        }
        if ($runnerPid -and !(Test-ProcessAlive $runnerPid)) {
            $tail = Get-LogTailText $logPaths
            if (!$tail) { $tail = "Logs are empty." }
            throw "Local API failed to start. Runner exited prematurely.`n$tail"
        }
    }
    return $null
}

function Wait-LocalApiProcess($apiKey, $port, $serverPid, $runnerPid, $logPaths) {
    $headers = @{ "X-API-Key" = $apiKey }
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        if ($serverPid -and !(Test-ProcessAlive $serverPid)) {
            $tail = Get-LogTailText $logPaths
            if (!$tail) { $tail = "Logs are empty." }
            throw "Local API terminated before becoming ready.`n$tail"
        }
        if ($runnerPid -and !(Test-ProcessAlive $runnerPid) -and !$serverPid) {
            $tail = Get-LogTailText $logPaths
            if (!$tail) { $tail = "Logs are empty." }
            throw "Local API runner terminated before becoming ready.`n$tail"
        }
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$port/health" -Headers $headers -TimeoutSec 3
            if ($response.StatusCode -eq 200) { return $true }
        } catch {}
    }
    return $false
}

function Escape-PsSingleQuoted($value) {
    return ([string]$value).Replace("'", "''")
}

function ConvertTo-Base64Utf8($value) {
    return [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes([string]$value))
}

function Write-Utf8BomText($path, $text) {
    $encoding = [System.Text.UTF8Encoding]::new($true)
    [System.IO.File]::WriteAllText($path, $text, $encoding)
}

function Write-ServerRunner($scriptPath, $pidFile, $repo, $apiKey, $mode, $branch, $sessionTitle, $commitAllowed, $runtimeDir, $serverLog, $runsDir, $serverDir, $pythonExe, $port, $serverOutLog, $serverErrLog) {
    $repoEsc = Escape-PsSingleQuoted $repo
    $apiKeyEsc = Escape-PsSingleQuoted $apiKey
    $modeEsc = Escape-PsSingleQuoted $mode
    $branchEsc = Escape-PsSingleQuoted $branch
    $sessionTitleEsc = Escape-PsSingleQuoted $sessionTitle
    $commitAllowedEsc = Escape-PsSingleQuoted $commitAllowed
    $runtimeDirEsc = Escape-PsSingleQuoted $runtimeDir
    $serverLogEsc = Escape-PsSingleQuoted $serverLog
    $runsDirEsc = Escape-PsSingleQuoted $runsDir
    $serverDirEsc = Escape-PsSingleQuoted $serverDir
    $pythonExeEsc = Escape-PsSingleQuoted $pythonExe
    $serverOutLogEsc = Escape-PsSingleQuoted $serverOutLog
    $serverErrLogEsc = Escape-PsSingleQuoted $serverErrLog
    $pidFileEsc = Escape-PsSingleQuoted $pidFile

    $content = @"
`$ErrorActionPreference = "Stop"
try {
    chcp.com 65001 > `$null
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    `$OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

`$env:REPO_ROOT = '$repoEsc'
`$env:REPO_TOOLS_API_KEY = '$apiKeyEsc'
`$env:REPO_TOOLS_MODE = '$modeEsc'
`$env:REPO_TOOLS_BRANCH = '$branchEsc'
`$env:REPO_TOOLS_SESSION_TITLE = '$sessionTitleEsc'
`$env:REPO_TOOLS_INITIAL_TASK = ''
`$env:REPO_TOOLS_COMMIT_ALLOWED = '$commitAllowedEsc'
`$env:REPO_TOOLS_HOME = '$runtimeDirEsc'
`$env:REPO_TOOLS_LOG_FILE = '$serverLogEsc'
`$env:REPO_TOOLS_RUNS_DIR = '$runsDirEsc'
`$env:PYTHONPATH = '$serverDirEsc' + [System.IO.Path]::PathSeparator + `$env:PYTHONPATH

Set-Location -LiteralPath '$serverDirEsc'
`$p = Start-Process -FilePath '$pythonExeEsc' -ArgumentList @('-m', 'uvicorn', 'repo_tools:app', '--host', '127.0.0.1', '--port', '$port') -WorkingDirectory '$serverDirEsc' -RedirectStandardOutput '$serverOutLogEsc' -RedirectStandardError '$serverErrLogEsc' -WindowStyle Hidden -PassThru
Set-Content -LiteralPath '$pidFileEsc' -Value `$p.Id -Encoding ASCII
Wait-Process -Id `$p.Id
"@
    Write-Utf8BomText $scriptPath $content
}

function Invoke-SessionApi($apiKey, $port, $path) {
    $headers = @{ "X-API-Key" = $apiKey }
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Method Get -Uri "http://127.0.0.1:$port$path" -Headers $headers -TimeoutSec 5
        $content = $null
        if ($response.RawContentStream) {
            $response.RawContentStream.Position = 0
            $reader = [System.IO.StreamReader]::new($response.RawContentStream, [System.Text.Encoding]::UTF8)
            try {
                $content = $reader.ReadToEnd()
            } finally {
                $reader.Dispose()
            }
        }
        if (!$content) { $content = [string]$response.Content }
        $value = $content | ConvertFrom-Json
        return [pscustomobject]@{ ok = $true; value = $value; error = $null }
    } catch {
        return [pscustomobject]@{ ok = $false; value = $null; error = $_.Exception.Message }
    }
}

function Assert-SessionIsolation($apiKey, $port, $expectedRepo, $expectedBranch, $expectedMode) {
    $health = Invoke-SessionApi $apiKey $port "/health"
    if (!$health.ok) {
        throw "New session does not respond to /health: $($health.error)"
    }

    $actualRepo = [string]$health.value.repoRoot
    if ($actualRepo -and ((Resolve-Path -LiteralPath $actualRepo).Path -ne (Resolve-Path -LiteralPath $expectedRepo).Path)) {
        throw "New session responds with a different project. Expected: $expectedRepo, got: $actualRepo"
    }

    $session = Invoke-SessionApi $apiKey $port "/session"
    if (!$session.ok) {
        throw "New session does not respond to /session: $($session.error)"
    }

    $actualBranch = [string]$session.value.branch
    $actualMode = [string]$session.value.mode
    if ($actualBranch -and $actualBranch -ne $expectedBranch) {
        throw "New session responds with a different branch. Expected: $expectedBranch, got: $actualBranch"
    }
    if ($actualMode -and $actualMode -ne $expectedMode) {
        throw "New session responds with a different mode. Expected: $expectedMode, got: $actualMode"
    }

    return [pscustomobject]@{
        repoRoot = $actualRepo
        branch = $actualBranch
        mode = $actualMode
    }
}

function Wait-TunnelUrl($tunnelLog, $tunnelErrLog) {
    for ($i=0; $i -lt 80; $i++) {
        Start-Sleep -Seconds 1
        $log = ""
        foreach ($p in @($tunnelLog, $tunnelErrLog)) {
            if (Test-Path -LiteralPath $p) {
                $log += "`n" + (Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue)
            }
        }
        if ($log) {
            $m = [regex]::Match($log, "https://[a-zA-Z0-9-]+\.trycloudflare\.com")
            if ($m.Success) { return $m.Value }
        }
    }
    return $null
}

function New-Branch($repo, $prefix) {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $branch = "promptql/$prefix-$stamp"
    & git -C $repo switch -c $branch
    if ($LASTEXITCODE -ne 0) { throw "Failed to create branch $branch" }
    return $branch
}

function Test-ProcessAlive($processId) {
    if (!$processId) { return $false }
    try {
        $p = Get-Process -Id ([int]$processId) -ErrorAction Stop
        return ($null -ne $p)
    } catch {
        return $false
    }
}

function Stop-Pid($processId) {
    if (!$processId) { return }
    Stop-Process -Id ([int]$processId) -Force -ErrorAction SilentlyContinue
}

function Stop-Old {
    Get-CimInstance Win32_Process | Where-Object {
        $_.CommandLine -like "*repo_tools:app*" -or
        $_.CommandLine -like "*cloudflared*tunnel*--url*localhost*" -or
        $_.CommandLine -like "*RepoPilotBridge*sessions*run-server.ps1*" -or
        $_.CommandLine -like "*RepoPilotBridge*sessions*run-tunnel.ps1*"
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Header($subtitle = "") {
    Clear-Host
    Write-Host ""
    Write-Host "RepoPilot Bridge" -ForegroundColor Cyan
    Write-Host "----------------------------------------" -ForegroundColor DarkCyan
    if ($subtitle) {
        Write-Host $subtitle -ForegroundColor DarkCyan
        Write-Host ""
    }
}

function Get-RepoLabel($repo) {
    try { return Split-Path -Leaf $repo } catch { return $repo }
}

function Normalize-ExistingPath($path) {
    try { return (Resolve-Path -LiteralPath $path).Path.ToLowerInvariant() } catch { return ([string]$path).ToLowerInvariant() }
}

function Get-RunningSessionsForRepo($repo) {
    $target = Normalize-ExistingPath $repo
    return @(Get-Sessions | Where-Object {
        $_.status -eq "running" -and (Normalize-ExistingPath $_.repo) -eq $target
    })
}

function Save-SessionJson($sessionDir, $session) {
    $session | ConvertTo-Json -Depth 20 | Set-Content -Path (Join-Path $sessionDir "session.json") -Encoding UTF8
}

function Load-SessionJson($sessionDir) {
    $path = Join-Path $sessionDir "session.json"
    if (!(Test-Path -LiteralPath $path)) { return $null }
    try { return Get-Content -Raw -LiteralPath $path | ConvertFrom-Json } catch { return $null }
}

function Write-SessionFiles($sessionDir, $connectPrompt, $taskPrompt, $apiKey, $providerId, $sessionInfo) {
    $connectPrompt | Set-Content -Path (Join-Path $sessionDir "connect-prompt.txt") -Encoding UTF8
    $taskPrompt | Set-Content -Path (Join-Path $sessionDir "task-prompt.txt") -Encoding UTF8
    $apiKey | Set-Content -Path (Join-Path $sessionDir "api-key.txt") -Encoding UTF8
    $providerId | Set-Content -Path (Join-Path $sessionDir "provider-id.txt") -Encoding UTF8
    $sessionInfo | Set-Content -Path (Join-Path $sessionDir "session-info.txt") -Encoding UTF8

@"
CONNECTION PROMPT:
$connectPrompt

TASK TEMPLATE:
$taskPrompt

X-API-KEY:
$apiKey

PROVIDER ID:
$providerId
"@ | Set-Content -Path (Join-Path $sessionDir "all.txt") -Encoding UTF8
}

function Get-Sessions {
    $items = @()
    if (!(Test-Path -LiteralPath $SessionsDir)) { return @() }
    foreach ($dir in Get-ChildItem -LiteralPath $SessionsDir -Directory -ErrorAction SilentlyContinue) {
        $session = Load-SessionJson $dir.FullName
        if (!$session) { continue }

        $serverAlive = Test-ProcessAlive $session.serverPid
        $tunnelAlive = Test-ProcessAlive $session.tunnelPid
        $status = if ($serverAlive -and $tunnelAlive) { "running" } elseif ($serverAlive -or $tunnelAlive) { "partial" } else { "stopped" }

        $items += [pscustomobject]@{
            id = [string]$session.id
            repo = [string]$session.repo
            mode = [string]$session.mode
            branch = [string]$session.branch
            title = [string]$session.title
            startedAt = [string]$session.startedAt
            localPort = [int]$session.localPort
            tunnelUrl = [string]$session.tunnelUrl
            providerId = [string]$session.providerId
            apiKey = [string]$session.apiKey
            commitAllowed = [bool]$session.commitAllowed
            sessionDir = [string]$session.sessionDir
            serverPid = $session.serverPid
            tunnelPid = $session.tunnelPid
            serverAlive = $serverAlive
            tunnelAlive = $tunnelAlive
            status = $status
            serverOutLog = [string]$session.serverOutLog
            serverErrLog = [string]$session.serverErrLog
            tunnelOutLog = [string]$session.tunnelOutLog
            tunnelErrLog = [string]$session.tunnelErrLog
        }
    }
    return @($items | Sort-Object startedAt -Descending)
}

function Select-Mode {
    Header "New Session"
    Write-Host "Mode:" -ForegroundColor Cyan
    Write-Host "  1. Safe view               read only"
    Write-Host "  2. Autopilot               new branch promptql/*, code + tests + commit"
    Write-Host "  3. Continue session        continue current promptql/* branch"
    Write-Host "  4. Full mode               extended mode inside the repository"
    Write-Host ""
    $modeChoice = Read-Host "Choice"
    if ($modeChoice -notmatch "^[1-4]$") { throw "Invalid mode" }
    return $modeChoice
}

function Select-Repo {
    $repos = @(Load-Repos)
    Header "Project Selection"
    Write-Host "Repositories / Projects:" -ForegroundColor Cyan
    for ($i=0; $i -lt $repos.Count; $i++) { Write-Host ("  {0}. {1}" -f ($i+1), $repos[$i]) }
    Write-Host ""
    Write-Host "  N. Add new project path"
    Write-Host ""
    $repoChoice = Read-Host "Choice"
    $repoChoice = [string]$repoChoice
    $typedPath = $repoChoice.Trim().Trim([char]34)

    if ($repoChoice -match "^[Nn]$") {
        $repo = Read-Host "Full path to project / git repository"
        $repo = Ensure-GitRepo $repo
        Save-Repo $repo
        return $repo
    }
    if ($repoChoice -match "^\d+$") {
        $idx = [int]$repoChoice - 1
        if ($idx -lt 0 -or $idx -ge $repos.Count) { throw "Invalid repository number" }
        $repo = [string]$repos[$idx]
        if (!(Test-Path -LiteralPath $repo)) { throw "Repository no longer exists: $repo" }
        Save-Repo $repo
        return $repo
    }
    if ($typedPath -and (Test-Path -LiteralPath $typedPath)) {
        $repo = Ensure-GitRepo $typedPath
        Save-Repo $repo
        return $repo
    }
    throw "Invalid choice. Enter a number from the list, N to add a project, or the full path to a project folder."
}

function Build-Prompts($providerId, $tunnelUrl, $mode, $branch, $sessionTitle, $commitAllowed) {
    $connectPrompt = @"
I have started RepoPilot Bridge.

Create a separate custom API integration for this session.

Important: use the provider id below. Do not reuse an old provider id if it is bound to a different trycloudflare host.
Do not update the integration of another active session. If an integration with this provider id already exists, you may update only that one. If you see an error like "URL ... is not allowed" / "Allowed base URLs: ...", it means an old provider or credential was used. In this case, create a new provider id from the line below and reconnect the key in the secure card.

- provider id: $providerId
- protocol: api
- name: $providerId
- base_url: $tunnelUrl
- api_docs_url: $tunnelUrl/openapi.json
- credential type: api_key
- credential header: X-API-Key
- prefix: empty

Do not ask to send the key in a regular chat message. Use the secure connection card.

Session:
- mode: $mode
- branch: $branch
- session name: $sessionTitle
- provider id: $providerId
- commitAllowed: $commitAllowed
- pushAllowed: false

Important: the session name is only a label for RepoPilot history. Do not treat it as the task description and do not start working based on it.

Before starting:
1. GET /session
2. GET /health
3. GET /git/status
4. Verify that /session repoRoot and branch match this session, rather than another active integration.

Rules:
- after connecting, wait for a separate message from the user with the actual task;
- if there is no task yet, just verify the connection and ask the user to send the task;
- for large output, use capture=file;
- do not create utility/helper scripts for commit/push/check (e.g. commit2.py, push_and_check.py, run_check.py);
- use /git/cleanup-generated before committing;
- use /git/commit for commits;
- never do git push.
"@

    $taskPrompt = @"
Task for autopilot:

First replace this block with the actual user task:

<INSERT WHAT NEEDS TO BE DONE IN THE PROJECT HERE>

RepoPilot session name: $sessionTitle
This name is only for history and returning to the session. Do not execute it as a task unless there is an actual task description above.

First:
1. GET /session
2. GET /git/status
3. GET /git/changed-files

Then work autonomously strictly according to the actual task above.

Allowed:
- read and write files in the repository;
- run dev commands;
- run tests/build;
- clean generated files via /git/cleanup-generated;
- commit via /git/commit if checks are green.

Forbidden:
- git push;
- helper scripts for orchestration/commit/push/check in the repository;
- reading secrets;
- escaping the repo root.

At the end show:
- commit hash if there was a commit;
- git status;
- git log -1 --stat;
- task report.
"@
    return [pscustomobject]@{ connect = $connectPrompt; task = $taskPrompt }
}

function Start-NewSession {
    $modeChoice = Select-Mode
    $repo = Select-Repo

    $sessionTitle = Read-Host "Session name (history label only, not the task for AI)"
    if (!$sessionTitle) { $sessionTitle = "RepoPilot Session" }

    $mode = "read_only"
    $commitAllowed = "false"
    $branch = Get-Branch $repo
    $branchPrefix = ""

    switch ($modeChoice) {
        "1" { $mode = "read_only"; $commitAllowed = "false" }
        "2" { $mode = "autopilot"; $commitAllowed = "true"; $branchPrefix = "autopilot" }
        "3" {
            $mode = "autopilot"; $commitAllowed = "true"
            if (-not $branch.StartsWith("promptql/")) {
                Write-Host "Current branch is not promptql/*: $branch" -ForegroundColor Yellow
                if (!(Ask-Yes "Continue on this branch?" $false)) { return $null }
            }
        }
        "4" { $mode = "full"; $commitAllowed = "true"; $branchPrefix = "full" }
    }

    $sameRepoSessions = @(Get-RunningSessionsForRepo $repo)
    if ($sameRepoSessions.Count -gt 0 -and $mode -ne "read_only") {
        Write-Host ""
        Write-Host "This project path is already open in another active session:" -ForegroundColor Yellow
        foreach ($s in $sameRepoSessions) {
            Write-Host " - $($s.id) | $($s.mode) | $($s.branch) | $($s.tunnelUrl)" -ForegroundColor Yellow
        }
        Write-Host "For two parallel tasks in one project, a separate clone/worktree is required. Otherwise, the sessions will overwrite the same branch and files." -ForegroundColor Yellow
        if (!(Ask-Yes "Continue anyway on the same path?" $false)) { return $null }
    }

    if ($branchPrefix) {
        $branch = New-Branch $repo $branchPrefix
    }

    $apiKey = (([guid]::NewGuid().ToString("N")) + ([guid]::NewGuid().ToString("N")))
    $cf = Find-Cloudflared
    $sessionId = (Get-Date -Format "yyyyMMdd-HHmmss") + "-" + ([guid]::NewGuid().ToString("N").Substring(0, 6))
    $sessionDir = Join-Path $SessionsDir $sessionId
    $sessionLogsDir = Join-Path $sessionDir "logs"
    $runsDir = Join-Path $sessionDir "runs"
    $serverOutLog = Join-Path $sessionLogsDir "uvicorn.out.log"
    $serverErrLog = Join-Path $sessionLogsDir "uvicorn.err.log"
    $serverLog = Join-Path $sessionLogsDir "repo-tools.jsonl"
    $tunnelOutLog = Join-Path $sessionLogsDir "cloudflared.out.log"
    $tunnelErrLog = Join-Path $sessionLogsDir "cloudflared.err.log"
    $localPort = Get-FreeLocalPort

    New-Item -ItemType Directory -Force -Path $sessionDir | Out-Null
    New-Item -ItemType Directory -Force -Path $sessionLogsDir | Out-Null
    New-Item -ItemType Directory -Force -Path $runsDir | Out-Null

    foreach ($p in @($serverOutLog, $serverErrLog, $serverLog, $tunnelOutLog, $tunnelErrLog)) {
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }

    $env:REPO_ROOT = $repo
    $env:REPO_ROOT_B64 = ConvertTo-Base64Utf8 $repo
    $env:REPO_TOOLS_API_KEY = $apiKey
    $env:REPO_TOOLS_MODE = $mode
    $env:REPO_TOOLS_BRANCH = $branch
    $env:REPO_TOOLS_SESSION_TITLE = $sessionTitle
    $env:REPO_TOOLS_SESSION_TITLE_B64 = ConvertTo-Base64Utf8 $sessionTitle
    $env:REPO_TOOLS_INITIAL_TASK = ""
    $env:REPO_TOOLS_INITIAL_TASK_B64 = ConvertTo-Base64Utf8 ""
    $env:REPO_TOOLS_COMMIT_ALLOWED = $commitAllowed
    $env:REPO_TOOLS_HOME = $RuntimeDir
    $env:REPO_TOOLS_LOG_FILE = $serverLog
    $env:REPO_TOOLS_RUNS_DIR = $runsDir

    Header "Starting Session"
    Write-Host "Project: $repo"
    Write-Host "Mode  : $mode"
    Write-Host "Port  : $localPort"
    Write-Host ""

    Write-Host "Starting local API in background..." -ForegroundColor Yellow
    $serverLogPaths = @($serverErrLog, $serverOutLog)
    $previousPythonPath = $env:PYTHONPATH
    try {
        $env:PYTHONPATH = if ($previousPythonPath) { "$ServerDir$([System.IO.Path]::PathSeparator)$previousPythonPath" } else { $ServerDir }
        $serverProc = Start-Process -FilePath $PythonExe `
            -ArgumentList @("-m", "uvicorn", "--app-dir", $ServerDir, "repo_tools:app", "--host", "127.0.0.1", "--port", "$localPort") `
            -WorkingDirectory $ServerDir `
            -RedirectStandardOutput $serverOutLog `
            -RedirectStandardError $serverErrLog `
            -WindowStyle Hidden `
            -PassThru
    } finally {
        $env:PYTHONPATH = $previousPythonPath
    }
    $serverPid = $serverProc.Id

    if (!(Wait-LocalApiProcess $apiKey $localPort $serverPid $null $serverLogPaths)) {
        Stop-Pid $serverPid
        $tail = Get-LogTailText $serverLogPaths
        if (!$tail) { $tail = "Logs are empty." }
        throw "Local API did not respond in 20 seconds.`n$tail"
    }

    $isolation = Assert-SessionIsolation $apiKey $localPort $repo $branch $mode

    Write-Host "Starting Cloudflare tunnel in background..." -ForegroundColor Yellow
    $tunnelProc = Start-Process -FilePath $cf `
        -ArgumentList @("tunnel", "--url", "http://localhost:$localPort") `
        -RedirectStandardOutput $tunnelOutLog `
        -RedirectStandardError $tunnelErrLog `
        -WindowStyle Hidden `
        -PassThru

    $tunnelUrl = Wait-TunnelUrl $tunnelOutLog $tunnelErrLog
    if (!$tunnelUrl) {
        Stop-Pid $tunnelProc.Id
        Stop-Pid $serverPid
        throw "Failed to get tunnel URL. Logs: $tunnelOutLog / $tunnelErrLog"
    }

    $tunnelHost = ([uri]$tunnelUrl).Host
    $providerSuffix = ($tunnelHost -replace "\.trycloudflare\.com$", "") -replace "[^a-zA-Z0-9-]", "-"
    $providerId = "repo-tools-$providerSuffix"
    $prompts = Build-Prompts $providerId $tunnelUrl $mode $branch $sessionTitle $commitAllowed

    $sessionInfo = @"
Repository  : $repo
Mode        : $mode
Branch      : $branch
Session     : $sessionTitle
Session ID  : $sessionId
Local API   : http://127.0.0.1:$localPort
Tunnel URL  : $tunnelUrl
Provider ID : $providerId
"@
    Write-SessionFiles $sessionDir $prompts.connect $prompts.task $apiKey $providerId $sessionInfo

    $session = [ordered]@{
        id = $sessionId
        repo = $repo
        mode = $mode
        branch = $branch
        title = $sessionTitle
        startedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        localPort = $localPort
        tunnelUrl = $tunnelUrl
        providerId = $providerId
        apiKey = $apiKey
        commitAllowed = ($commitAllowed -eq "true")
        verifiedRepoRoot = $isolation.repoRoot
        verifiedBranch = $isolation.branch
        verifiedMode = $isolation.mode
        sessionDir = $sessionDir
        serverPid = $serverPid
        tunnelPid = $tunnelProc.Id
        serverOutLog = $serverOutLog
        serverErrLog = $serverErrLog
        tunnelOutLog = $tunnelOutLog
        tunnelErrLog = $tunnelErrLog
    }
    Save-SessionJson $sessionDir $session

    Write-Host ""
    Write-Host "Session started." -ForegroundColor Green
    Write-Host "Tunnel URL  : $tunnelUrl"
    Write-Host "Provider ID : $providerId"
    Write-Host "Session dir : $sessionDir"
    return (Load-SessionJson $sessionDir)
}

function Copy-SessionFile($session, $fileName, $message) {
    $path = Join-Path $session.sessionDir $fileName
    if (!(Test-Path -LiteralPath $path)) {
        Write-Host "File not found: $path" -ForegroundColor Yellow
        return
    }
    Get-Content -Raw -LiteralPath $path | Set-Clipboard
    Write-Host $message -ForegroundColor Green
}

function Show-LogTail($session) {
    Header "Session Logs"
    $paths = @($session.serverOutLog, $session.serverErrLog)
    if ($session.serverRunnerOutLog) { $paths += $session.serverRunnerOutLog }
    if ($session.serverRunnerErrLog) { $paths += $session.serverRunnerErrLog }
    $paths += @($session.tunnelOutLog, $session.tunnelErrLog)
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path) {
            Write-Host "---- $path" -ForegroundColor DarkCyan
            Get-Content -LiteralPath $path -Tail 20 -ErrorAction SilentlyContinue
            Write-Host ""
        }
    }
    Read-Host "Press Enter to return" | Out-Null
}

function Stop-Session($session) {
    Stop-Pid $session.tunnelPid
    Stop-Pid $session.serverPid
    Stop-Pid $session.serverRunnerPid
    Write-Host "Session stopped: $($session.id)" -ForegroundColor Yellow
}

function Session-Menu($session) {
    while ($true) {
        $fresh = Load-SessionJson $session.sessionDir
        if ($fresh) { $session = $fresh }
        $serverAlive = Test-ProcessAlive $session.serverPid
        $tunnelAlive = Test-ProcessAlive $session.tunnelPid
        $status = if ($serverAlive -and $tunnelAlive) { "running" } elseif ($serverAlive -or $tunnelAlive) { "partial" } else { "stopped" }

        Header "Session $($session.id)"
        Write-Host "Status      : $status"
        Write-Host "Repository  : $($session.repo)"
        Write-Host "Mode        : $($session.mode)"
        Write-Host "Branch      : $($session.branch)"
        Write-Host "Session     : $($session.title)"
        Write-Host "Local API   : http://127.0.0.1:$($session.localPort)"
        Write-Host "Tunnel URL  : $($session.tunnelUrl)"
        Write-Host "Provider ID : $($session.providerId)"
        Write-Host "Folder      : $($session.sessionDir)"
        Write-Host ""
        Write-Host "Copy:"
        Write-Host "  C = Connection prompt"
        Write-Host "  T = Task template"
        Write-Host "  K = X-API-Key"
        Write-Host "  P = Provider ID"
        Write-Host "  A = All"
        Write-Host ""
        Write-Host "Management:"
        Write-Host "  L = Last log lines"
        Write-Host "  S = Stop this session"
        Write-Host "  B = Back"
        Write-Host ""
        $x = Read-Host "Choice"

        if ($x -match "^[Cc]$") { Copy-SessionFile $session "connect-prompt.txt" "Connection prompt copied." }
        elseif ($x -match "^[Tt]$") { Copy-SessionFile $session "task-prompt.txt" "Task template copied." }
        elseif ($x -match "^[Kk]$") { Copy-SessionFile $session "api-key.txt" "Key copied." }
        elseif ($x -match "^[Pp]$") { Copy-SessionFile $session "provider-id.txt" "Provider ID copied." }
        elseif ($x -match "^[Aa]$") { Copy-SessionFile $session "all.txt" "All copied." }
        elseif ($x -match "^[Ll]$") { Show-LogTail $session }
        elseif ($x -match "^[Ss]$") {
            if (Ask-Yes "Stop this session?" $false) {
                Stop-Session $session
                Read-Host "Press Enter to return" | Out-Null
                return
            }
        }
        elseif ($x -match "^[Bb]$") { return }
    }
}

function Show-Manager {
    while ($true) {
        $sessions = @(Get-Sessions)
        Header "Session Manager"
        if ($sessions.Count -eq 0) {
            Write-Host "No active or saved sessions yet." -ForegroundColor DarkYellow
        } else {
            Write-Host "Sessions:" -ForegroundColor Cyan
            for ($i=0; $i -lt $sessions.Count; $i++) {
                $s = $sessions[$i]
                $color = if ($s.status -eq "running") { "Green" } elseif ($s.status -eq "partial") { "Yellow" } else { "DarkGray" }
                $line = "{0}. [{1}] {2} | {3} | {4} | {5}" -f ($i+1), $s.status, (Get-RepoLabel $s.repo), $s.mode, $s.title, $s.tunnelUrl
                Write-Host $line -ForegroundColor $color
            }
        }
        Write-Host ""
        Write-Host "Actions:"
        Write-Host "  N = New session / second project"
        Write-Host "  number = Open session and copy data"
        Write-Host "  R = Refresh list"
        Write-Host "  D = Doctor check"
        Write-Host "  X = Stop all servers and tunnels"
        Write-Host "  Q = Quit manager (sessions will keep running)"
        Write-Host ""
        $x = Read-Host "Choice"

        if ($x -match "^[Nn]$") {
            try {
                $createdSession = Start-NewSession
                if ($createdSession) { Session-Menu $createdSession }
            } catch {
                Write-Host ""
                Write-Host "Failed to start session: $($_.Exception.Message)" -ForegroundColor Red
                Read-Host "Press Enter to return" | Out-Null
            }
        }
        elseif ($x -match "^[Rr]$") { continue }
        elseif ($x -match "^[Dd]$") { powershell -ExecutionPolicy Bypass -File (Join-Path $Root "doctor.ps1") -NoPause; Read-Host "Press Enter to return" | Out-Null }
        elseif ($x -match "^[Xx]$") {
            if (Ask-Yes "Stop all RepoPilot servers and tunnels?" $false) {
                Stop-Old
                Write-Host "All servers and tunnels stopped." -ForegroundColor Yellow
                Read-Host "Press Enter to return" | Out-Null
            }
        }
        elseif ($x -match "^[Qq]$") { return }
        elseif ($x -match "^\d+$") {
            $idx = [int]$x - 1
            if ($idx -ge 0 -and $idx -lt $sessions.Count) {
                Session-Menu $sessions[$idx]
            }
        }
    }
}

Ensure-Installed
Show-Manager
