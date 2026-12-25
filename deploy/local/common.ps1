# Shared by start.ps1, ask.ps1 and stop.ps1. Must run on Windows PowerShell 5.1: keep this file ASCII-only.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$SettingsFile = Join-Path $PSScriptRoot '.env'

function Stop-WithMessage([string]$Message) {
    Write-Host ''
    Write-Host $Message -ForegroundColor Red
    exit 1
}

# Reads KEY=value lines; undoes the quoting done by Format-SettingValue.
function Read-Settings {
    $settings = @{}
    foreach ($line in [IO.File]::ReadAllLines($SettingsFile)) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
            $key = $Matches[1]
            $value = $Matches[2].Trim()
            if ($value -match "^'(.*)'$") { $value = $Matches[1].Replace("\'", "'") }
            $settings[$key] = $value
        }
    }
    return $settings
}

function Get-Setting($Settings, [string]$Key, [string]$Default) {
    if ($Settings[$Key]) { return $Settings[$Key] }
    return $Default
}

# Single quotes make Docker Compose take the value literally ($, #, spaces, ...).
function Format-SettingValue([string]$Value) {
    return "'" + $Value.Replace("'", "\'") + "'"
}

# Exit code of a docker command whose output does not matter. Windows PowerShell would turn stderr output into a script error.
function Get-DockerExitCode([string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    & docker @Arguments 2>&1 | Out-Null
    return $LASTEXITCODE
}

function Get-ComposeArguments {
    $composeArgs = @('compose', '-f', (Join-Path $PSScriptRoot 'docker-compose.yml'))
    if ((Test-Path $SettingsFile) -and (Read-Settings)['DPI_GPU'] -eq 'true') {
        $composeArgs += @('-f', (Join-Path $PSScriptRoot 'docker-compose.gpu.yml'))
    }
    if ($DebugApp) { $composeArgs += @('-f', (Join-Path $PSScriptRoot 'docker-compose.debug.yml')) }
    return $composeArgs
}

# Output goes straight to the console (progress bars need that); callers check $LASTEXITCODE.
function Invoke-Compose([string[]]$Arguments) {
    $composeArgs = (Get-ComposeArguments) + $Arguments
    & docker @composeArgs
}

# HTTP call that returns the body as UTF-8 text (Windows PowerShell guesses another charset when none is declared).
function Invoke-Http([string]$Method, [string]$Uri, $Body, [string]$ContentType, $Headers = @{}, [int]$TimeoutSec = 30) {
    $request = @{ Method = $Method; Uri = $Uri; Headers = $Headers; UseBasicParsing = $true; TimeoutSec = $TimeoutSec }
    if ($null -ne $Body) { $request.Body = [Text.Encoding]::UTF8.GetBytes($Body); $request.ContentType = $ContentType }
    $response = Invoke-WebRequest @request
    return [Text.Encoding]::UTF8.GetString($response.RawContentStream.ToArray())
}

function Test-Url([string]$Uri) {
    try { Invoke-Http 'GET' $Uri | Out-Null; return $true } catch { return $false }
}
