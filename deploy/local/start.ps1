# Starts the local test stack. Run it through start-local.cmd, or debug-local.cmd to open the Java debug port. Must run on Windows PowerShell 5.1: keep this file ASCII-only.
param([switch]$DebugApp)
. (Join-Path $PSScriptRoot 'common.ps1')

function Write-Step([string]$Text) {
    Write-Host ''
    Write-Host "== $Text" -ForegroundColor Cyan
}

# llama3.1:8b plus the rest of the stack used just under 10 GB when measured. On Windows, Docker often gets only half of the memory.
function Show-MemoryWarning {
    $memoryGb = [math]::Round([double](& docker info --format '{{.MemTotal}}') / 1GB, 1)
    if ($memoryGb -ge 11) { return }
    Write-Host "Docker has only $memoryGb GB of memory; the AI model and the rest need about 11 GB, so questions may fail." -ForegroundColor Yellow
    Write-Host 'If this machine has 16 GB or more: create the file .wslconfig in your user folder with these two lines,' -ForegroundColor Yellow
    Write-Host 'then quit Docker Desktop, run "wsl --shutdown" and start again:' -ForegroundColor Yellow
    Write-Host "  [wsl2]`n  memory=12GB"
}

function Read-Value([string]$Prompt, [string]$Default) {
    $answer = Read-Host "$Prompt [$Default]"
    if ($answer) { return $answer.Trim() }
    return $Default
}

function Confirm-Docker {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Stop-WithMessage 'Docker is not installed. Install Docker Desktop (https://www.docker.com/products/docker-desktop/), start it once, then run this again.'
    }
    if ((Get-DockerExitCode @('info')) -ne 0) {
        $desktop = if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe' }
        if (-not $desktop -or -not (Test-Path $desktop)) { Stop-WithMessage 'Docker is installed but not running. Start it, then run this again.' }
        Write-Host 'Starting Docker Desktop (this can take a few minutes) ...'
        Start-Process $desktop
        $deadline = (Get-Date).AddMinutes(5)
        while ((Get-DockerExitCode @('info')) -ne 0) {
            if ((Get-Date) -gt $deadline) { Stop-WithMessage 'Docker Desktop did not become ready. Check its window, then run this again.' }
            Start-Sleep -Seconds 5
        }
    }
    if ((Get-DockerExitCode @('compose', 'version')) -ne 0) { Stop-WithMessage 'This Docker has no "docker compose". Update Docker Desktop, then run this again.' }
}

function Write-SettingsFile([string[]]$Lines) {
    [IO.File]::WriteAllText($SettingsFile, ($Lines -join "`n") + "`n") # UTF-8 without BOM
}

function New-Settings($Previous) {
    Write-Host 'Where is your PostgreSQL with pgvector? Press Enter to accept the value in brackets.'
    $pgHost = Read-Value '  Host' 'localhost'
    $pgPort = Read-Value '  Port' (Get-Setting $Previous 'PG_PORT' '5432')
    $pgDatabase = Read-Value '  Database (use an empty one, not your real data)' (Get-Setting $Previous 'PG_DATABASE' 'dpi')
    $pgUser = Read-Value '  User' (Get-Setting $Previous 'PG_USER' 'postgres')
    $pgPassword = (New-Object PSCredential 'x', (Read-Host '  Password' -AsSecureString)).GetNetworkCredential().Password
    # Containers reach this machine under a special name; "localhost" would be the container itself.
    if (@('localhost', '127.0.0.1', '::1') -contains $pgHost) { $pgHost = 'host.docker.internal' }

    $connection = @(
        "PG_HOST=$(Format-SettingValue $pgHost)",
        "PG_PORT=$(Format-SettingValue $pgPort)",
        "PG_DATABASE=$(Format-SettingValue $pgDatabase)",
        "PG_USER=$(Format-SettingValue $pgUser)",
        "PG_PASSWORD=$(Format-SettingValue $pgPassword)"
    )
    if (Test-Path $SettingsFile) {
        # Only replace the connection; everything else may have been edited by hand.
        $kept = [IO.File]::ReadAllLines($SettingsFile) | Where-Object { $_ -notmatch '^\s*PG_(HOST|PORT|DATABASE|USER|PASSWORD)=' }
        Write-SettingsFile (@($kept) + $connection)
        return
    }

    $lines = @(
        '# Settings of the local test stack, written by start-local.cmd. Contains passwords: never commit or share it.',
        '# Edit it and run start-local.cmd again, or delete it to be asked again.',
        '',
        '# Your own PostgreSQL + pgvector. host.docker.internal is this machine, seen from a container.',
        $connection,
        '',
        '# AI model (Ollama tag). DPI_GPU=true uses an NVIDIA graphics card.',
        'DPI_CHAT_MODEL=llama3.1:8b',
        'DPI_GPU=false',
        '',
        '# Logs: a bundled Elasticsearch with made-up sample logs. To read your own Elasticsearch instead, empty COMPOSE_PROFILES',
        '# and fill in the lines below it (use host.docker.internal if it runs on this machine).',
        'COMPOSE_PROFILES=sample-logs',
        '#DPI_ES_URIS=https://elasticsearch.example.org:9200',
        '#DPI_ES_INDEX_PATTERN=logstash-*',
        '#DPI_ES_USER=',
        '#DPI_ES_PASSWORD=',
        '#DPI_ES_API_KEY=',
        '',
        '# Change these if a port is already in use.',
        'APP_PORT=8080',
        'MANAGEMENT_PORT=8081',
        'KEYCLOAK_PORT=8180',
        'DEBUG_PORT=5005',
        '',
        '# Generated. Password of the Keycloak user "tester" (all roles) and of the Keycloak administrator "admin".',
        "LOCAL_TEST_PASSWORD=$([guid]::NewGuid().ToString('N'))"
    )
    Write-SettingsFile ($lines | ForEach-Object { $_ })
}

function Confirm-Database {
    while ($true) {
        Invoke-Compose @('run', '--rm', 'db-check')
        $code = $LASTEXITCODE
        $database = (Read-Settings)['PG_DATABASE']
        if ($code -eq 0) { Write-Host 'Connected, and pgvector is available.'; return }
        Write-Host ''
        if ($code -eq 3 -and (Read-Value "Database '$database' does not exist. Create it? (y/n)" 'y') -eq 'y') {
            Invoke-Compose @('run', '--rm', 'db-create')
            if ($LASTEXITCODE -eq 0) { continue }
        }
        $hint = switch ($code) {
            3 { "Database '$database' does not exist." }
            4 { "The pgvector extension could not be enabled in '$database' (reason above). Install pgvector on that server, or run CREATE EXTENSION vector there as an administrator." }
            5 { "Database '$database' already contains tables that are not from this app. Use an empty database." }
            default { 'Could not connect to PostgreSQL (reason above). Is it running, and are the details right?' }
        }
        Write-Host $hint -ForegroundColor Yellow
        if ((Read-Value 'Enter the database details again? (y/n)' 'y') -ne 'y') { Stop-WithMessage 'Stopped: the app needs the database.' }
        New-Settings (Read-Settings)
    }
}

function Wait-ForApp($Settings) {
    $keycloak = "http://127.0.0.1:$(Get-Setting $Settings 'KEYCLOAK_PORT' '8180')/realms/dpi"
    $health = "http://127.0.0.1:$(Get-Setting $Settings 'MANAGEMENT_PORT' '8081')/actuator/health/readiness"
    $deadline = (Get-Date).AddMinutes(5)
    while (-not ((Test-Url $health) -and (Test-Url $keycloak))) {
        $running = Invoke-Compose @('ps', '--status', 'running', '--services')
        if ((Get-Date) -gt $deadline -or $running -notcontains 'app' -or $running -notcontains 'keycloak') {
            Invoke-Compose @('logs', '--no-log-prefix', '--tail', '40', 'app', 'keycloak')
            Stop-WithMessage 'The app did not start. The last log lines are above.'
        }
        Start-Sleep -Seconds 3
    }
}

Write-Step 'Checking Docker'
Confirm-Docker
Show-MemoryWarning

Write-Step 'Checking your PostgreSQL database'
if (-not (Test-Path $SettingsFile)) { New-Settings @{} }
Confirm-Database
$settings = Read-Settings

Write-Step 'Downloading the AI models (several GB the first time)'
Invoke-Compose @('run', '--rm', 'models')
if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'The model download failed. Check the internet connection and run this again; it continues where it stopped.' }

if ($settings['COMPOSE_PROFILES'] -match 'sample-logs') {
    Write-Step 'Loading the sample logs'
    Invoke-Compose @('run', '--rm', 'sample-logs')
    if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'The sample logs could not be loaded (reason above).' }
}

Write-Step 'Building and starting the app (a few minutes the first time)'
Invoke-Compose @('up', '-d', '--build', '--remove-orphans')
if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'The app could not be started (reason above). If a port is already in use, change it in deploy\local\.env.' }
Wait-ForApp $settings

Write-Host ''
Write-Host 'Ready.' -ForegroundColor Green
Write-Host "  API:       http://localhost:$(Get-Setting $settings 'APP_PORT' '8080')"
Write-Host "  Keycloak:  http://localhost:$(Get-Setting $settings 'KEYCLOAK_PORT' '8180')  (user tester; password in deploy\local\.env)"
if ($DebugApp) { Write-Host "  Debugger:  127.0.0.1:$(Get-Setting $settings 'DEBUG_PORT' '5005')  (Eclipse steps: deploy\local\README.md)" }
Write-Host 'Logs are read about 30 seconds after the start, then every minute.'
Write-Host 'Next: double-click ask-local.cmd to ask a question, and stop-local.cmd when you are done.'
