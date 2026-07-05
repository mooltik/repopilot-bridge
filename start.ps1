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
    throw "repo_tools.py не найден. Проверенные папки: $($candidates -join ', ')"
}

$ServerDir = Resolve-ServerDir $Root

New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
New-Item -ItemType Directory -Force -Path $LogsDir | Out-Null
New-Item -ItemType Directory -Force -Path $SessionsDir | Out-Null

function Ask-Yes($text, $defaultYes = $true) {
    $suffix = if ($defaultYes) { "Д/н" } else { "д/Н" }
    $answer = Read-Host "$text [$suffix]"
    if (!$answer) { return $defaultYes }
    return $answer -match "^[ДдYy]"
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
    throw "cloudflared не найден. Запустите install.ps1 ещё раз или перезапустите PowerShell."
}

function Ensure-Installed {
    $missing = @()
    if (!(Test-Path $PythonExe)) { $missing += "Python runtime / virtualenv RepoPilot" }
    if (!(Get-Command git -ErrorAction SilentlyContinue)) { $missing += "Git" }
    try { Find-Cloudflared | Out-Null } catch { $missing += "cloudflared" }

    if ($missing.Count -gt 0) {
        Write-Host "Не хватает компонентов:" -ForegroundColor Yellow
        foreach ($m in $missing) { Write-Host " - $m" }
        if (Ask-Yes "Запустить install.ps1 сейчас?" $true) {
            powershell -ExecutionPolicy Bypass -File (Join-Path $Root "install.ps1")
        } else { throw "Настройка отменена." }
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
        throw "Папка не найдена: $path"
    }

    $path = (Resolve-Path -LiteralPath $path).Path
    if (Test-Path -LiteralPath (Join-Path $path ".git")) {
        return $path
    }

    Write-Host ""
    Write-Host "В этой папке нет Git-репозитория: $path" -ForegroundColor Yellow
    Write-Host "RepoPilot использует Git для diff, веток и безопасного commit."
    if (!(Ask-Yes "Инициализировать Git в этой папке сейчас?" $true)) {
        throw "Папка не является git-репозиторием: $path"
    }

    & git -C $path init | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Не удалось выполнить git init в папке: $path" }

    & git -C $path config user.email "repopilot@example.local" | Out-Null
    & git -C $path config user.name "RepoPilot Bridge" | Out-Null
    & git -C $path commit --allow-empty -m "chore: initialize repository for RepoPilot" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Не удалось создать стартовый empty commit в: $path" }

    Write-Host "Git-репозиторий инициализирован." -ForegroundColor Green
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
            if (!$tail) { $tail = "Логи пустые." }
            throw "Локальный API не смог запуститься. Runner завершился раньше времени.`n$tail"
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
            if (!$tail) { $tail = "Логи пустые." }
            throw "Локальный API завершился до готовности.`n$tail"
        }
        if ($runnerPid -and !(Test-ProcessAlive $runnerPid) -and !$serverPid) {
            $tail = Get-LogTailText $logPaths
            if (!$tail) { $tail = "Логи пустые." }
            throw "Локальный API runner завершился до готовности.`n$tail"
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
        throw "Новая сессия не отвечает на /health: $($health.error)"
    }

    $actualRepo = [string]$health.value.repoRoot
    if ($actualRepo -and ((Resolve-Path -LiteralPath $actualRepo).Path -ne (Resolve-Path -LiteralPath $expectedRepo).Path)) {
        throw "Новая сессия отвечает не тем проектом. Ожидался: $expectedRepo, получен: $actualRepo"
    }

    $session = Invoke-SessionApi $apiKey $port "/session"
    if (!$session.ok) {
        throw "Новая сессия не отвечает на /session: $($session.error)"
    }

    $actualBranch = [string]$session.value.branch
    $actualMode = [string]$session.value.mode
    if ($actualBranch -and $actualBranch -ne $expectedBranch) {
        throw "Новая сессия отвечает не той веткой. Ожидалась: $expectedBranch, получена: $actualBranch"
    }
    if ($actualMode -and $actualMode -ne $expectedMode) {
        throw "Новая сессия отвечает не тем режимом. Ожидался: $expectedMode, получен: $actualMode"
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
    if ($LASTEXITCODE -ne 0) { throw "Не удалось создать ветку $branch" }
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
ПОДСКАЗКА ПОДКЛЮЧЕНИЯ:
$connectPrompt

ШАБЛОН ЗАДАЧИ:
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
    Header "Новая сессия"
    Write-Host "Режим:" -ForegroundColor Cyan
    Write-Host "  1. Безопасный просмотр     только чтение"
    Write-Host "  2. Автопилот               новая ветка promptql/*, код + тесты + commit"
    Write-Host "  3. Продолжить сессию       продолжить текущую promptql/* ветку"
    Write-Host "  4. Полный режим            расширенный режим внутри репозитория"
    Write-Host ""
    $modeChoice = Read-Host "Выбор"
    if ($modeChoice -notmatch "^[1-4]$") { throw "Неверный режим" }
    return $modeChoice
}

function Select-Repo {
    $repos = @(Load-Repos)
    Header "Выбор проекта"
    Write-Host "Репозитории / проекты:" -ForegroundColor Cyan
    for ($i=0; $i -lt $repos.Count; $i++) { Write-Host ("  {0}. {1}" -f ($i+1), $repos[$i]) }
    Write-Host ""
    Write-Host "  N. Добавить новый путь к проекту"
    Write-Host ""
    $repoChoice = Read-Host "Выбор"
    $repoChoice = [string]$repoChoice
    $typedPath = $repoChoice.Trim().Trim([char]34)

    if ($repoChoice -match "^[Nn]$") {
        $repo = Read-Host "Полный путь к проекту / git-репозиторию"
        $repo = Ensure-GitRepo $repo
        Save-Repo $repo
        return $repo
    }
    if ($repoChoice -match "^\d+$") {
        $idx = [int]$repoChoice - 1
        if ($idx -lt 0 -or $idx -ge $repos.Count) { throw "Неверный номер репозитория" }
        $repo = [string]$repos[$idx]
        if (!(Test-Path -LiteralPath $repo)) { throw "Репозиторий больше не существует: $repo" }
        Save-Repo $repo
        return $repo
    }
    if ($typedPath -and (Test-Path -LiteralPath $typedPath)) {
        $repo = Ensure-GitRepo $typedPath
        Save-Repo $repo
        return $repo
    }
    throw "Неверный выбор. Введите номер из списка, N для добавления проекта или полный путь к папке проекта."
}

function Build-Prompts($providerId, $tunnelUrl, $mode, $branch, $sessionTitle, $commitAllowed) {
    $connectPrompt = @"
Я запустил RepoPilot Bridge.

Создай отдельную custom API integration для этой сессии.

Важно: используй provider id ниже. Не переиспользуй старый provider id repo-tools, если он привязан к другому trycloudflare host.
Не обновляй интеграцию другой активной сессии. Если интеграция с таким provider id уже существует, можно обновить только её. Если видишь ошибку вида "URL ... is not allowed" / "Allowed base URLs: ...", значит был использован старый provider или старый credential. В этом случае создай новый provider id из строки ниже и подключи ключ заново в защищённой карточке.

- provider id: $providerId
- protocol: api
- name: $providerId
- base_url: $tunnelUrl
- api_docs_url: $tunnelUrl/openapi.json
- credential type: api_key
- credential header: X-API-Key
- prefix: empty

Не проси отправлять ключ обычным сообщением в чат. Используй защищённую карточку подключения.

Сессия:
- режим: $mode
- ветка: $branch
- название сессии: $sessionTitle
- provider id: $providerId
- commitAllowed: $commitAllowed
- pushAllowed: false

Важно: название сессии - это только метка для истории RepoPilot. Не воспринимай его как задачу и не начинай работу по нему.

Перед началом:
1. GET /session
2. GET /health
3. GET /git/status
4. Проверь, что /session repoRoot и branch совпадают с этой сессией, а не с другой активной интеграцией.

Правила:
- после подключения дождись отдельного сообщения пользователя с реальным ТЗ;
- если реального ТЗ нет, только проверь подключение и попроси пользователя прислать задачу;
- для большого вывода используй capture=file;
- не создавай служебные helper-скрипты для commit/push/check вроде commit2.py, push_and_check.py, run_check.py;
- перед commit используй /git/cleanup-generated;
- для commit используй /git/commit;
- никогда не делай git push.
"@

    $taskPrompt = @"
Задача для автопилота:

Сначала замени этот блок на реальное ТЗ пользователя:

<ВСТАВЬ СЮДА ЧТО НУЖНО СДЕЛАТЬ В ПРОЕКТЕ>

Название сессии RepoPilot: $sessionTitle
Это название нужно только для истории и возврата к сессии. Не выполняй его как задачу, если выше нет настоящего ТЗ.

Сначала:
1. GET /session
2. GET /git/status
3. GET /git/changed-files

Дальше работай автономно строго по реальному ТЗ выше.

Разрешено:
- читать и писать файлы в репозитории;
- запускать dev-команды;
- запускать тесты/build;
- чистить generated files через /git/cleanup-generated;
- делать commit через /git/commit, если проверки зелёные.

Запрещено:
- git push;
- служебные helper-скрипты для orchestration/commit/push/check в репозитории;
- чтение секретов;
- выход за пределы repo root.

В конце покажи:
- commit hash, если был commit;
- git status;
- git log -1 --stat;
- task report.
"@
    return [pscustomobject]@{ connect = $connectPrompt; task = $taskPrompt }
}

function Start-NewSession {
    $modeChoice = Select-Mode
    $repo = Select-Repo

    $sessionTitle = Read-Host "Название сессии (только для истории, не ТЗ для AI)"
    if (!$sessionTitle) { $sessionTitle = "Сессия RepoPilot" }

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
                Write-Host "Текущая ветка не promptql/*: $branch" -ForegroundColor Yellow
                if (!(Ask-Yes "Продолжить на этой ветке?" $false)) { return $null }
            }
        }
        "4" { $mode = "full"; $commitAllowed = "true"; $branchPrefix = "full" }
    }

    $sameRepoSessions = @(Get-RunningSessionsForRepo $repo)
    if ($sameRepoSessions.Count -gt 0 -and $mode -ne "read_only") {
        Write-Host ""
        Write-Host "Этот путь проекта уже открыт в другой активной сессии:" -ForegroundColor Yellow
        foreach ($s in $sameRepoSessions) {
            Write-Host " - $($s.id) | $($s.mode) | $($s.branch) | $($s.tunnelUrl)" -ForegroundColor Yellow
        }
        Write-Host "Для двух параллельных задач в одном проекте нужен отдельный clone/worktree. Иначе сессии будут менять одну и ту же ветку и файлы." -ForegroundColor Yellow
        if (!(Ask-Yes "Всё равно продолжить на этом же пути?" $false)) { return $null }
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

    Header "Запуск сессии"
    Write-Host "Проект: $repo"
    Write-Host "Режим : $mode"
    Write-Host "Порт  : $localPort"
    Write-Host ""

    Write-Host "Запускаю локальный API в фоне..." -ForegroundColor Yellow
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
        if (!$tail) { $tail = "Логи пустые." }
        throw "Локальный API не ответил за 20 секунд.`n$tail"
    }

    $isolation = Assert-SessionIsolation $apiKey $localPort $repo $branch $mode

    Write-Host "Запускаю Cloudflare tunnel в фоне..." -ForegroundColor Yellow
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
        throw "Не удалось получить URL туннеля. Логи: $tunnelOutLog / $tunnelErrLog"
    }

    $tunnelHost = ([uri]$tunnelUrl).Host
    $providerSuffix = ($tunnelHost -replace "\.trycloudflare\.com$", "") -replace "[^a-zA-Z0-9-]", "-"
    $providerId = "repo-tools-$providerSuffix"
    $prompts = Build-Prompts $providerId $tunnelUrl $mode $branch $sessionTitle $commitAllowed

    $sessionInfo = @"
Репозиторий : $repo
Режим       : $mode
Ветка       : $branch
Сессия      : $sessionTitle
Session ID  : $sessionId
Локальный API: http://127.0.0.1:$localPort
URL туннеля : $tunnelUrl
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
    Write-Host "Сессия запущена." -ForegroundColor Green
    Write-Host "URL туннеля : $tunnelUrl"
    Write-Host "Provider ID : $providerId"
    Write-Host "Папка сессии: $sessionDir"
    return (Load-SessionJson $sessionDir)
}

function Copy-SessionFile($session, $fileName, $message) {
    $path = Join-Path $session.sessionDir $fileName
    if (!(Test-Path -LiteralPath $path)) {
        Write-Host "Файл не найден: $path" -ForegroundColor Yellow
        return
    }
    Get-Content -Raw -LiteralPath $path | Set-Clipboard
    Write-Host $message -ForegroundColor Green
}

function Show-LogTail($session) {
    Header "Логи сессии"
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
    Read-Host "Enter для возврата" | Out-Null
}

function Stop-Session($session) {
    Stop-Pid $session.tunnelPid
    Stop-Pid $session.serverPid
    Stop-Pid $session.serverRunnerPid
    Write-Host "Сессия остановлена: $($session.id)" -ForegroundColor Yellow
}

function Session-Menu($session) {
    while ($true) {
        $fresh = Load-SessionJson $session.sessionDir
        if ($fresh) { $session = $fresh }
        $serverAlive = Test-ProcessAlive $session.serverPid
        $tunnelAlive = Test-ProcessAlive $session.tunnelPid
        $status = if ($serverAlive -and $tunnelAlive) { "running" } elseif ($serverAlive -or $tunnelAlive) { "partial" } else { "stopped" }

        Header "Сессия $($session.id)"
        Write-Host "Статус      : $status"
        Write-Host "Репозиторий : $($session.repo)"
        Write-Host "Режим       : $($session.mode)"
        Write-Host "Ветка       : $($session.branch)"
        Write-Host "Сессия      : $($session.title)"
        Write-Host "Локальный API: http://127.0.0.1:$($session.localPort)"
        Write-Host "URL туннеля : $($session.tunnelUrl)"
        Write-Host "Provider ID : $($session.providerId)"
        Write-Host "Папка       : $($session.sessionDir)"
        Write-Host ""
        Write-Host "Копировать:"
        Write-Host "  C = подсказка подключения"
        Write-Host "  T = шаблон задачи"
        Write-Host "  K = X-API-Key"
        Write-Host "  P = provider id"
        Write-Host "  A = всё"
        Write-Host ""
        Write-Host "Управление:"
        Write-Host "  L = последние строки логов"
        Write-Host "  S = остановить эту сессию"
        Write-Host "  B = назад"
        Write-Host ""
        $x = Read-Host "Выбор"

        if ($x -match "^[Cc]$") { Copy-SessionFile $session "connect-prompt.txt" "Подсказка подключения скопирована." }
        elseif ($x -match "^[Tt]$") { Copy-SessionFile $session "task-prompt.txt" "Шаблон задачи скопирован." }
        elseif ($x -match "^[Kk]$") { Copy-SessionFile $session "api-key.txt" "Ключ скопирован." }
        elseif ($x -match "^[Pp]$") { Copy-SessionFile $session "provider-id.txt" "Provider ID скопирован." }
        elseif ($x -match "^[Aa]$") { Copy-SessionFile $session "all.txt" "Всё скопировано." }
        elseif ($x -match "^[Ll]$") { Show-LogTail $session }
        elseif ($x -match "^[Ss]$") {
            if (Ask-Yes "Остановить эту сессию?" $false) {
                Stop-Session $session
                Read-Host "Enter для возврата" | Out-Null
                return
            }
        }
        elseif ($x -match "^[Bb]$") { return }
    }
}

function Show-Manager {
    while ($true) {
        $sessions = @(Get-Sessions)
        Header "Менеджер сессий"
        if ($sessions.Count -eq 0) {
            Write-Host "Активных или сохранённых сессий пока нет." -ForegroundColor DarkYellow
        } else {
            Write-Host "Сессии:" -ForegroundColor Cyan
            for ($i=0; $i -lt $sessions.Count; $i++) {
                $s = $sessions[$i]
                $color = if ($s.status -eq "running") { "Green" } elseif ($s.status -eq "partial") { "Yellow" } else { "DarkGray" }
                $line = "{0}. [{1}] {2} | {3} | {4} | {5}" -f ($i+1), $s.status, (Get-RepoLabel $s.repo), $s.mode, $s.title, $s.tunnelUrl
                Write-Host $line -ForegroundColor $color
            }
        }
        Write-Host ""
        Write-Host "Действия:"
        Write-Host "  N = новая сессия / второй проект"
        Write-Host "  номер = открыть сессию и копировать данные"
        Write-Host "  R = обновить список"
        Write-Host "  D = doctor-проверка"
        Write-Host "  X = остановить все серверы и туннели"
        Write-Host "  Q = выйти из менеджера, сессии продолжат работать"
        Write-Host ""
        $x = Read-Host "Выбор"

        if ($x -match "^[Nn]$") {
            try {
                $createdSession = Start-NewSession
                if ($createdSession) { Session-Menu $createdSession }
            } catch {
                Write-Host ""
                Write-Host "Не удалось запустить сессию: $($_.Exception.Message)" -ForegroundColor Red
                Read-Host "Enter для возврата" | Out-Null
            }
        }
        elseif ($x -match "^[Rr]$") { continue }
        elseif ($x -match "^[Dd]$") { powershell -ExecutionPolicy Bypass -File (Join-Path $Root "doctor.ps1") -NoPause; Read-Host "Enter для возврата" | Out-Null }
        elseif ($x -match "^[Xx]$") {
            if (Ask-Yes "Остановить все серверы и туннели RepoPilot?" $false) {
                Stop-Old
                Write-Host "Все серверы и туннели остановлены." -ForegroundColor Yellow
                Read-Host "Enter для возврата" | Out-Null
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
