# CI check of the parts that depend on Windows PowerShell 5.1. Docker is replaced by a stub; the stack itself is not started.
. (Join-Path $PSScriptRoot 'common.ps1')
function Assert-Equal($Expected, $Actual, [string]$What) {
    if ($Expected -ne $Actual) { throw "${What}: expected <$Expected>, got <$Actual>" }
    Write-Host "ok  $What"
}

foreach ($script in Get-ChildItem $PSScriptRoot -Filter *.ps1) {
    $errors = $null
    [Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$errors) | Out-Null
    Assert-Equal 0 @($errors).Count "$($script.Name) parses on PowerShell $($PSVersionTable.PSVersion)"
}

$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
New-Item -ItemType Directory $work | Out-Null
$SettingsFile = Join-Path $work '.env'
$password = 'p$w#1 ''"x'
[IO.File]::WriteAllText($SettingsFile, "# comment`nPG_PASSWORD=$(Format-SettingValue $password)`nAPP_PORT=8080`n")
Assert-Equal $password (Read-Settings)['PG_PASSWORD'] 'password with special characters survives the settings file'
Assert-Equal '8080' (Read-Settings)['APP_PORT'] 'plain setting'

# stderr output must not abort the scripts, and exit codes must come through
[IO.File]::WriteAllText((Join-Path $work 'docker.cmd'), "@echo off`r`necho some warning 1>&2`r`necho %*`r`nexit /b 3`r`n")
$env:PATH = "$work;$env:PATH"
Assert-Equal 3 (Get-DockerExitCode @('info')) 'exit code of a quiet docker call'
$output = Invoke-Compose @('ps', '--services')
Assert-Equal 3 $LASTEXITCODE 'exit code of a compose call'
Assert-Equal $true ("$output" -match 'docker-compose\.yml.* ps --services') 'compose arguments'

# HTTP helper: UTF-8 body although the server declares no charset
$listener = New-Object Net.HttpListener
$listener.Prefixes.Add('http://127.0.0.1:18099/')
$listener.Start()
$job = Start-Job -ArgumentList (Join-Path $PSScriptRoot 'common.ps1') -ScriptBlock {
    param($common) . $common
    Invoke-Http 'POST' 'http://127.0.0.1:18099/x' '{"q":1}' 'application/json' @{ Authorization = 'Bearer t' }
}
$context = $listener.GetContext()
Assert-Equal 'Bearer t' $context.Request.Headers['Authorization'] 'authorization header'
$text = 'caf' + [char]0xE9
$bytes = [Text.Encoding]::UTF8.GetBytes($text)
$context.Response.ContentType = 'application/json'
$context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
$context.Response.Close()
Assert-Equal $text (Receive-Job $job -Wait -AutoRemoveJob) 'UTF-8 response'
$listener.Stop()
Assert-Equal $false (Test-Url 'http://127.0.0.1:18099/x') 'unreachable address'
Remove-Item -Recurse -Force $work
exit 0
