param(
    [int]$Port = 8765,
    [string]$AutoHotkeyPath
)

$ErrorActionPreference = 'Stop'

$serverScript = Join-Path $PSScriptRoot 'editor/StartServer.ps1'
$pidFile = Join-Path $PSScriptRoot '.eval-server.pid'
$baseUrl = "http://127.0.0.1:$Port"
$healthUrl = "$baseUrl/health"
$editorUrl = "$baseUrl/editor"

if (-not (Test-Path -LiteralPath $serverScript -PathType Leaf)) {
    throw "Server script not found: $serverScript"
}

function Test-ServerHealthy {
    param([string]$Url)
    try {
        $response = Invoke-RestMethod -Uri $Url -Method Get -TimeoutSec 1
        return $response -and $response.ok -eq $true
    }
    catch {
        return $false
    }
}

function Stop-ManagedServer {
    param([string]$PidPath)

    if (-not (Test-Path -LiteralPath $PidPath -PathType Leaf)) {
        return
    }

    try {
        $serverPid = [int](Get-Content -LiteralPath $PidPath -Raw).Trim()
        Stop-Process -Id $serverPid -Force -ErrorAction SilentlyContinue
        Write-Host "Stopped eval server (PID: $serverPid)."
    }
    catch {
        Write-Host "Could not stop eval server from pid file: $PidPath"
    }
    finally {
        Remove-Item -LiteralPath $PidPath -Force -ErrorAction SilentlyContinue
    }
}

# 1. Always stop any previous server and clean up the PID file
Stop-ManagedServer -PidPath $pidFile

$serverProcess = $null
if (Test-Path -LiteralPath $pidFile -PathType Leaf) {
    try {
        $existingPid = [int](Get-Content -LiteralPath $pidFile -Raw).Trim()
        $existingProcess = Get-Process -Id $existingPid -ErrorAction SilentlyContinue
        if ($existingProcess -and (Test-ServerHealthy -Url $healthUrl)) {
            Write-Host "Eval server is already running (PID: $existingPid)."
        }
        else {
            Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    }
}

if (-not (Test-Path -LiteralPath $pidFile -PathType Leaf)) {
    $argList = @('-ExecutionPolicy', 'Bypass', '-File', $serverScript, '-Port', $Port)
    if ($AutoHotkeyPath) {
        $argList += @('-AutoHotkeyPath', $AutoHotkeyPath)
    }

    $serverProcess = Start-Process -FilePath 'powershell' -ArgumentList $argList -PassThru
    Set-Content -LiteralPath $pidFile -Value $serverProcess.Id -NoNewline -Encoding ASCII
    $startedServer = $true

    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-ServerHealthy -Url $healthUrl) {
            $ready = $true
            break
        }
    }

    if (-not $ready) {
        throw "Eval server did not become ready at $healthUrl"
    }

    Write-Host "Eval server started (PID: $($serverProcess.Id)) at $baseUrl"
}

Start-Process $editorUrl
Write-Host "RunEditor completed."

