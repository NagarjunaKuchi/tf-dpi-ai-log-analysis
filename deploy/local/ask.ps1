# Asks the running local stack a question and prints the report. Must run on Windows PowerShell 5.1: keep this file ASCII-only.
param([string]$Question)
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not (Test-Path $SettingsFile)) { Stop-WithMessage 'Run start-local.cmd first.' }
$settings = Read-Settings
$api = "http://127.0.0.1:$(Get-Setting $settings 'APP_PORT' '8080')/api/v1/analyses"
$tokenUrl = "http://127.0.0.1:$(Get-Setting $settings 'KEYCLOAK_PORT' '8180')/realms/dpi/protocol/openid-connect/token"

if (-not $Question) {
    $example = 'Why did the identity service fail?'
    $Question = Read-Host "Your question [$example]"
    if (-not $Question) { $Question = $example }
}

try {
    $form = "grant_type=password&client_id=dpi-log-analysis&username=tester&password=$([uri]::EscapeDataString($settings['LOCAL_TEST_PASSWORD']))"
    $token = (Invoke-Http 'POST' $tokenUrl $form 'application/x-www-form-urlencoded' | ConvertFrom-Json).access_token
    $headers = @{ Authorization = "Bearer $token" }
    # long timeout: a debugger may be paused in the request
    $id = (Invoke-Http 'POST' $api (@{ question = $Question } | ConvertTo-Json) 'application/json' $headers 1800 | ConvertFrom-Json).analysisId
} catch {
    Stop-WithMessage "The question could not be sent: $($_.Exception.Message)`nIs the stack running? Run start-local.cmd."
}

Write-Host "Analysis $id is running. Without a graphics card this can take several minutes."
$failures = 0
$status = $null
do {
    Start-Sleep -Seconds 5
    Write-Host '.' -NoNewline
    try {
        $status = Invoke-Http 'GET' "$api/$id" $null $null $headers | ConvertFrom-Json
        $failures = 0
    } catch {
        # A breakpoint can hold up single requests, so give up only after several in a row.
        $failures++
        if ($failures -ge 10) { Stop-WithMessage "Lost contact with the app: $($_.Exception.Message)" }
    }
} while (-not $status -or @('QUEUED', 'RUNNING') -contains $status.status)
Write-Host ''
Write-Host "Status: $($status.status) $($status.failureReason)"

try { $report = Invoke-Http 'GET' "$api/$id/report" $null $null $headers | ConvertFrom-Json }
catch { Stop-WithMessage 'No report was produced.' }

function Write-List([string]$Title, $Items) {
    if (-not $Items) { return }
    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
    foreach ($item in $Items) { Write-Host "  - $item" }
}
Write-Host ''
Write-Host 'Summary' -ForegroundColor Cyan
Write-Host "  $($report.summary)"
Write-List 'Verified findings' ($report.verifiedFindings | ForEach-Object { "[$($_.category), $($_.confidence)] $($_.statement)" })
Write-List 'Suggested actions' $report.suggestedActions
Write-List 'Open questions' $report.openQuestions
Write-List 'Limitations' $report.limitations

$folder = Join-Path $PSScriptRoot 'reports'
New-Item -ItemType Directory -Force $folder | Out-Null
$file = Join-Path $folder "$id.json"
[IO.File]::WriteAllText($file, ($report | ConvertTo-Json -Depth 20))
Write-Host ''
Write-Host "Full report with the evidence: $file"
