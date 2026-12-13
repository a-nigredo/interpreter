param(
    [int]$Port = 8765,
    [string]$AutoHotkeyPath,
    [int]$EvalTimeoutSeconds = 10,
    [string]$PortFile,
    [string]$DiagnosticsLogPath
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($DiagnosticsLogPath))
{
    $DiagnosticsLogPath = Join-Path $env:TEMP ("interpreter-editor-diagnostics-" + (Get-Date -Format "yyyyMMdd") + ".log")
}

function Write-DiagnosticLog
{
    param([string]$Message)

    try
    {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
        Add-Content -LiteralPath $DiagnosticsLogPath -Value ("[$timestamp] " + $Message) -Encoding UTF8
    }
    catch
    {
        # Logging must never crash request handling.
    }
}

function Format-LogText
{
    param([string]$Text, [int]$MaxLength = 1000)

    if ($null -eq $Text)
    {
        return ''
    }

    $singleLine = $Text -replace "`r", ' ' -replace "`n", ' '
    if ($singleLine.Length -gt $MaxLength)
    {
        return $singleLine.Substring(0, $MaxLength) + ' ...<truncated>'
    }
    return $singleLine
}

function Resolve-AutoHotkeyPath
{
    param([string]$Candidate)

    if ($Candidate -and (Test-Path -LiteralPath $Candidate -PathType Leaf))
    {
        return $Candidate
    }

    $command = Get-Command 'AutoHotkey64.exe', 'AutoHotkey.exe' -ErrorAction SilentlyContinue |
            Select-Object -First 1
    if ($command)
    {
        return $command.Source
    }

    $installRoots = @(
        (Join-Path $env:ProgramFiles 'AutoHotkey'),
        (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }

    foreach ($root in $installRoots)
    {
        $candidates = @(
            (Join-Path $root 'v2\AutoHotkey64.exe'),
            (Join-Path $root 'v2\AutoHotkey.exe'),
            (Join-Path $root 'AutoHotkey64.exe'),
            (Join-Path $root 'AutoHotkey.exe')
        )
        $resolved = $candidates |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
                Select-Object -First 1
        if ($resolved)
        {
            return $resolved
        }
    }

    throw 'AutoHotkey v2 was not found. Pass -AutoHotkeyPath with the full path to AutoHotkey.exe.'
}

function Write-JsonResponse
{
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)]$Body,
        [int]$StatusCode = 200
    )

    $json = if ($Body -is [string])
    {
        $Body
    }
    else
    {
        $Body | ConvertTo-Json -Depth 20 -Compress
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $response = $Context.Response
    $response.StatusCode = $StatusCode
    $response.ContentType = 'application/json; charset=utf-8'
    $response.Headers['Access-Control-Allow-Origin'] = '*'
    $response.Headers['Access-Control-Allow-Headers'] = 'Content-Type'
    $response.Headers['Access-Control-Allow-Methods'] = 'POST, GET, OPTIONS'
    $response.ContentLength64 = $bytes.Length
    $response.OutputStream.Write($bytes, 0, $bytes.Length)
    $response.OutputStream.Close()
}

function Write-TextResponse
{
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$Body,
        [int]$StatusCode = 200,
        [string]$ContentType = 'text/plain; charset=utf-8'
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
    $response = $Context.Response
    $response.StatusCode = $StatusCode
    $response.ContentType = $ContentType
    $response.Headers['Access-Control-Allow-Origin'] = '*'
    $response.Headers['Access-Control-Allow-Headers'] = 'Content-Type'
    $response.Headers['Access-Control-Allow-Methods'] = 'POST, GET, OPTIONS'
    $response.ContentLength64 = $bytes.Length
    $response.OutputStream.Write($bytes, 0, $bytes.Length)
    $response.OutputStream.Close()
}

function Test-PortAvailable
{
    param([int]$Port)

    $probe = $null
    try
    {
        $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
        $probe.Start()
        return $true
    }
    catch
    {
        return $false
    }
    finally
    {
        if ($null -ne $probe)
        {
            try
            {
                $probe.Stop()
            }
            catch
            {
            }
        }
    }
}

function Resolve-ListenerPort
{
    param(
        [int]$RequestedPort,
        [int]$MaxAttempts = 100
    )

    if ($RequestedPort -lt 1 -or $RequestedPort -gt 65535)
    {
        throw "Invalid port: $RequestedPort. Use a value between 1 and 65535."
    }

    for ($offset = 0; $offset -lt $MaxAttempts; $offset++)
    {
        $candidate = $RequestedPort + $offset
        if ($candidate -gt 65535)
        {
            break
        }

        if (Test-PortAvailable -Port $candidate)
        {
            return $candidate
        }
    }

    throw "No available port found in range $RequestedPort-$([Math]::Min(65535, $RequestedPort + $MaxAttempts - 1))."
}

$ahk = Resolve-AutoHotkeyPath -Candidate $AutoHotkeyPath
$evalCliPath = Join-Path $PSScriptRoot 'EvalCli.ahk'
$formatCliPath = Join-Path $PSScriptRoot 'FormatCli.ahk'
$readCliPath = Join-Path $PSScriptRoot 'ReadCli.ahk'
$analyzeCliPath = Join-Path $PSScriptRoot 'AnalyzeCli.ahk'
if (-not (Test-Path -LiteralPath $evalCliPath -PathType Leaf))
{
    throw "EvalCli script was not found: $evalCliPath"
}
if (-not (Test-Path -LiteralPath $formatCliPath -PathType Leaf))
{
    throw "FormatCli script was not found: $formatCliPath"
}
if (-not (Test-Path -LiteralPath $readCliPath -PathType Leaf))
{
    throw "ReadCli script was not found: $readCliPath"
}
if (-not (Test-Path -LiteralPath $analyzeCliPath -PathType Leaf))
{
    throw "AnalyzeCli script was not found: $analyzeCliPath"
}

$requestedPort = $Port
$resolvedPort = Resolve-ListenerPort -RequestedPort $requestedPort

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:$resolvedPort/")
$listener.Prefixes.Add("http://localhost:$resolvedPort/")
$listener.Start()

if ($resolvedPort -ne $requestedPort)
{
    Write-Host "Requested port $requestedPort is unavailable. Using port $resolvedPort instead." -ForegroundColor Yellow
}

if (-not [string]::IsNullOrWhiteSpace($PortFile))
{
    Set-Content -LiteralPath $PortFile -Value $resolvedPort -NoNewline -Encoding ASCII
}

Write-Host "Evaluator server is running at http://127.0.0.1:$resolvedPort"
Write-Host "Press Ctrl+C to stop."
Write-Host "Diagnostics log: $DiagnosticsLogPath"
Write-DiagnosticLog "Server started on port $resolvedPort"

try
{
    while ($listener.IsListening)
    {
        $context = $listener.GetContext()
        $request = $context.Request
        $path = $request.Url.AbsolutePath

        if ($request.HttpMethod -eq 'GET' -and $path -like '*.js')
        {
            $fs = $null
            try
            {
                $baseDir = if ($PSScriptRoot)
                {
                    $PSScriptRoot
                }
                else
                {
                    $PWD.Path
                }
                $relativePath = $path.TrimStart('/')
                $requestedFile = [System.IO.Path]::GetFullPath((Join-Path -Path $baseDir -ChildPath $relativePath))
                $resolvedBaseDir = [System.IO.Path]::GetFullPath($baseDir)

                if (-not $requestedFile.StartsWith($resolvedBaseDir, [System.StringComparison]::OrdinalIgnoreCase))
                {
                    Write-JsonResponse -Context $context -Body @{ ok = $false; message = "Access denied" } -StatusCode 403
                }
                elseif (-not (Test-Path -Path $requestedFile -PathType Leaf))
                {
                    Write-JsonResponse -Context $context -Body @{ ok = $false; message = "JS file not found: $relativePath" } -StatusCode 404
                }
                else
                {
                    $fs = [System.IO.File]::OpenRead($requestedFile)

                    $context.Response.StatusCode = 200
                    $context.Response.ContentType = "application/javascript; charset=utf-8"
                    $context.Response.ContentLength64 = $fs.Length

                    $fs.CopyTo($context.Response.OutputStream)
                    $context.Response.Close()
                }
            }
            catch
            {
                Write-Host "ERROR serving JS ($path): $( $_.Exception.Message )" -ForegroundColor Red
                try
                {
                    $context.Response.Abort()
                }
                catch
                {
                }
            }
            finally
            {
                if ($null -ne $fs)
                {
                    $fs.Dispose()
                }
            }
            continue
        }
        elseif ($request.HttpMethod -eq 'GET' -and $path -eq '/editor')
        {
            $fs = $null
            try
            {
                $baseDir = if ($PSScriptRoot)
                {
                    $PSScriptRoot
                }
                else
                {
                    $PWD.Path
                }
                $editorPath = Join-Path -Path $baseDir -ChildPath 'Editor.html'

                if (-not (Test-Path -Path $editorPath -PathType Leaf))
                {
                    Write-JsonResponse -Context $context -Body @{
                        ok = $false
                        message = "Editor file not found: $editorPath"
                    } -StatusCode 404
                    continue
                }

                $fs = [System.IO.File]::OpenRead($editorPath)

                # Use $context.Response directly so it is never null
                $context.Response.StatusCode = 200
                $context.Response.ContentType = "text/html; charset=utf-8"
                $context.Response.ContentLength64 = $fs.Length

                $fs.CopyTo($context.Response.OutputStream)
            }
            catch
            {
                Write-Host "ERROR in /editor: $( $_.Exception.Message )" -ForegroundColor Red
                Write-JsonResponse -Context $context -Body @{
                    ok = $false
                    error = $_.Exception.Message
                } -StatusCode 500
            }
            finally
            {
                if ($null -ne $fs)
                {
                    $fs.Dispose()
                }
                # Make sure the response is closed if your loop doesn't already do it
                $context.Response.Close()
            }
            continue
        }
        elseif ($request.HttpMethod -eq 'OPTIONS')
        {
            Write-JsonResponse -Context $context -Body @{ ok = $true } -StatusCode 204
            continue
        }
        elseif ($request.HttpMethod -eq 'GET' -and $path -eq '/health')
        {
            Write-JsonResponse -Context $context -Body @{ ok = $true; service = 'eval-server' }
            continue
        }
        elseif ($request.HttpMethod -eq 'POST' -and ($path -eq '/eval' -or $path -eq '/format' -or $path -eq '/read' -or $path -eq '/analyze'))
        {
            $reader = [System.IO.StreamReader]::new($request.InputStream, $request.ContentEncoding)
            $rawBody = $reader.ReadToEnd()
            $reader.Close()

            $code = $null
            $globalEnv = ''
            $evalEnv = ''
            $formatIndentWidth = 2
            if ( [string]::IsNullOrWhiteSpace($rawBody))
            {
                Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Request body is empty' } -StatusCode 400
                continue
            }

            try
            {
                $payload = $rawBody | ConvertFrom-Json
                $code = $payload.code
                if ($payload.PSObject.Properties.Name -contains 'globalEnv' -and $null -ne $payload.globalEnv)
                {
                    $globalEnv = [string]$payload.globalEnv
                }
                if ($payload.PSObject.Properties.Name -contains 'evalEnv' -and $null -ne $payload.evalEnv)
                {
                    $evalEnv = [string]$payload.evalEnv
                }
                if ($payload.PSObject.Properties.Name -contains 'indentWidth' -and $null -ne $payload.indentWidth)
                {
                    $candidateIndent = 0
                    if ([int]::TryParse([string]$payload.indentWidth, [ref]$candidateIndent))
                    {
                        if ($candidateIndent -lt 1) { $candidateIndent = 1 }
                        if ($candidateIndent -gt 8) { $candidateIndent = 8 }
                        $formatIndentWidth = $candidateIndent
                    }
                }
            }
            catch
            {
                $code = $rawBody
            }

            if ($null -eq $code -and $path -eq '/analyze')
            {
                $code = ''
            }

            if ($path -ne '/analyze' -and [string]::IsNullOrWhiteSpace($code))
            {
                Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Missing code field' } -StatusCode 400
                continue
            }

            if ($path -eq '/format')
            {
                Write-DiagnosticLog ("/format request length=" + $code.Length + " indentWidth=" + $formatIndentWidth + " style=block sample='" + (Format-LogText -Text $code -MaxLength 300) + "'")
                $formatCodePath = Join-Path ([System.IO.Path]::GetTempPath()) ("format-code-" + [guid]::NewGuid().ToString('N') + '.lisp')
                $formatResultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("format-result-" + [guid]::NewGuid().ToString('N') + '.txt')
                $formatStdoutPath = Join-Path ([System.IO.Path]::GetTempPath()) ("format-stdout-" + [guid]::NewGuid().ToString('N') + '.txt')
                $formatStderrPath = Join-Path ([System.IO.Path]::GetTempPath()) ("format-stderr-" + [guid]::NewGuid().ToString('N') + '.txt')

                try
                {
                    Set-Content -LiteralPath $formatCodePath -Value $code -Encoding UTF8 -NoNewline
                    $formatArgs = @('/ErrorStdOut', $formatCliPath, $formatCodePath, $formatResultPath, '--indent-width', $formatIndentWidth.ToString())
                    $formatProcess = Start-Process -FilePath $ahk -ArgumentList $formatArgs `
                    -PassThru -NoNewWindow `
                    -RedirectStandardOutput $formatStdoutPath -RedirectStandardError $formatStderrPath

                    $formatTimedOut = $false
                    try
                    {
                        Wait-Process -Id $formatProcess.Id -Timeout $EvalTimeoutSeconds
                    }
                    catch
                    {
                        $formatTimedOut = $true
                        Stop-Process -Id $formatProcess.Id -Force -ErrorAction SilentlyContinue
                    }

                    $formatStdout = if (Test-Path -LiteralPath $formatStdoutPath)
                    {
                        Get-Content -LiteralPath $formatStdoutPath -Raw
                    }
                    else
                    {
                        ''
                    }
                    $formatStderr = if (Test-Path -LiteralPath $formatStderrPath)
                    {
                        Get-Content -LiteralPath $formatStderrPath -Raw
                    }
                    else
                    {
                        ''
                    }

                    if ($formatTimedOut)
                    {
                        Write-DiagnosticLog "/format response status=504 reason=timeout"
                        Write-TextResponse -Context $context -Body "Formatting timed out after $EvalTimeoutSeconds second(s)" -StatusCode 504
                        continue
                    }

                    $formatExitCode = $null
                    try
                    {
                        $formatProcess.Refresh()
                        $formatExitCode = $formatProcess.ExitCode
                    }
                    catch
                    {
                        $formatExitCode = $null
                    }

                    if ($null -ne $formatExitCode -and $formatExitCode -ne 0)
                    {
                        Write-DiagnosticLog ("/format backend exitCode=" + $formatExitCode + " stdout='" + (Format-LogText -Text $formatStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $formatStderr -MaxLength 500) + "'")
                        $details = if ([string]::IsNullOrWhiteSpace($formatStderr))
                        {
                            if ([string]::IsNullOrWhiteSpace($formatStdout))
                            {
                                "Formatting backend failed with exit code $formatExitCode."
                            }
                            else
                            {
                                $formatStdout.Trim()
                            }
                        }
                        else
                        {
                            $formatStderr.Trim()
                        }
                        Write-DiagnosticLog ("/format response status=500 body='" + (Format-LogText -Text $details -MaxLength 500) + "'")
                        Write-TextResponse -Context $context -Body $details -StatusCode 500
                        continue
                    }

                    if (-not (Test-Path -LiteralPath $formatResultPath))
                    {
                        Write-DiagnosticLog ("/format response status=500 reason=missing-output stdout='" + (Format-LogText -Text $formatStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $formatStderr -MaxLength 500) + "'")
                        Write-TextResponse -Context $context -Body 'Formatting backend produced no output.' -StatusCode 500
                        continue
                    }

                    $formattedText = Get-Content -LiteralPath $formatResultPath -Raw
                    Write-DiagnosticLog ("/format response status=200 length=" + $formattedText.Length + " sample='" + (Format-LogText -Text $formattedText -MaxLength 300) + "'")
                    Write-TextResponse -Context $context -Body $formattedText -StatusCode 200
                    continue
                }
                finally
                {
                    foreach ($pathToRemove in @($formatCodePath, $formatResultPath, $formatStdoutPath, $formatStderrPath))
                    {
                        if (Test-Path -LiteralPath $pathToRemove)
                        {
                            Remove-Item -LiteralPath $pathToRemove -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }

            if ($path -eq '/read')
            {
                Write-DiagnosticLog ("/read request length=" + $code.Length + " sample='" + (Format-LogText -Text $code -MaxLength 300) + "'")
                $readCodePath = Join-Path ([System.IO.Path]::GetTempPath()) ("read-code-" + [guid]::NewGuid().ToString('N') + '.lisp')
                $readResultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("read-result-" + [guid]::NewGuid().ToString('N') + '.json')
                $readStdoutPath = Join-Path ([System.IO.Path]::GetTempPath()) ("read-stdout-" + [guid]::NewGuid().ToString('N') + '.txt')
                $readStderrPath = Join-Path ([System.IO.Path]::GetTempPath()) ("read-stderr-" + [guid]::NewGuid().ToString('N') + '.txt')

                try
                {
                    Set-Content -LiteralPath $readCodePath -Value $code -Encoding UTF8 -NoNewline
                    $readArgs = @('/ErrorStdOut', $readCliPath, $readCodePath, $readResultPath)
                    $readProcess = Start-Process -FilePath $ahk -ArgumentList $readArgs `
                    -PassThru -NoNewWindow `
                    -RedirectStandardOutput $readStdoutPath -RedirectStandardError $readStderrPath

                    $readTimedOut = $false
                    try
                    {
                        Wait-Process -Id $readProcess.Id -Timeout $EvalTimeoutSeconds
                    }
                    catch
                    {
                        $readTimedOut = $true
                        Stop-Process -Id $readProcess.Id -Force -ErrorAction SilentlyContinue
                    }

                    $readStdout = if (Test-Path -LiteralPath $readStdoutPath)
                    {
                        Get-Content -LiteralPath $readStdoutPath -Raw
                    }
                    else
                    {
                        ''
                    }
                    $readStderr = if (Test-Path -LiteralPath $readStderrPath)
                    {
                        Get-Content -LiteralPath $readStderrPath -Raw
                    }
                    else
                    {
                        ''
                    }

                    if ($readTimedOut)
                    {
                        Write-DiagnosticLog "/read response status=504 reason=timeout"
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = "Read timed out after $EvalTimeoutSeconds second(s)" } -StatusCode 504
                        continue
                    }

                    $readExitCode = $null
                    try
                    {
                        $readProcess.Refresh()
                        $readExitCode = $readProcess.ExitCode
                    }
                    catch
                    {
                        $readExitCode = $null
                    }

                    if ($null -ne $readExitCode -and $readExitCode -ne 0)
                    {
                        Write-DiagnosticLog ("/read backend exitCode=" + $readExitCode + " stdout='" + (Format-LogText -Text $readStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $readStderr -MaxLength 500) + "'")
                        $details = if ([string]::IsNullOrWhiteSpace($readStderr))
                        {
                            if ([string]::IsNullOrWhiteSpace($readStdout))
                            {
                                "Read backend failed with exit code $readExitCode."
                            }
                            else
                            {
                                $readStdout.Trim()
                            }
                        }
                        else
                        {
                            $readStderr.Trim()
                        }
                        Write-DiagnosticLog ("/read response status=500 body='" + (Format-LogText -Text $details -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = $details } -StatusCode 500
                        continue
                    }

                    if (-not (Test-Path -LiteralPath $readResultPath))
                    {
                        Write-DiagnosticLog ("/read response status=500 reason=missing-output stdout='" + (Format-LogText -Text $readStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $readStderr -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Read backend produced no output.' } -StatusCode 500
                        continue
                    }

                    $readResult = Get-Content -LiteralPath $readResultPath -Raw
                    try
                    {
                        $parsedPayload = $readResult | ConvertFrom-Json
                        $statusCode = if ($parsedPayload.ok) { 200 } else { 400 }
                        Write-DiagnosticLog ("/read response status=" + $statusCode + " body='" + (Format-LogText -Text $readResult -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body $readResult -StatusCode $statusCode
                    }
                    catch
                    {
                        Write-DiagnosticLog ("/read response status=500 reason=invalid-json body='" + (Format-LogText -Text $readResult -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{
                            ok = $false
                            message = 'Read backend output was not valid JSON'
                            result = $readResult
                            stdout = $readStdout
                            stderr = $readStderr
                        } -StatusCode 500
                    }
                    continue
                }
                finally
                {
                    foreach ($pathToRemove in @($readCodePath, $readResultPath, $readStdoutPath, $readStderrPath))
                    {
                        if (Test-Path -LiteralPath $pathToRemove)
                        {
                            Remove-Item -LiteralPath $pathToRemove -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }

            if ($path -eq '/analyze')
            {
                Write-DiagnosticLog ("/analyze request length=" + $code.Length + " sample='" + (Format-LogText -Text $code -MaxLength 300) + "'")
                $analyzeCodePath = Join-Path ([System.IO.Path]::GetTempPath()) ("analyze-code-" + [guid]::NewGuid().ToString('N') + '.lisp')
                $analyzeResultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("analyze-result-" + [guid]::NewGuid().ToString('N') + '.json')
                $analyzeStdoutPath = Join-Path ([System.IO.Path]::GetTempPath()) ("analyze-stdout-" + [guid]::NewGuid().ToString('N') + '.txt')
                $analyzeStderrPath = Join-Path ([System.IO.Path]::GetTempPath()) ("analyze-stderr-" + [guid]::NewGuid().ToString('N') + '.txt')

                try
                {
                    Set-Content -LiteralPath $analyzeCodePath -Value $code -Encoding UTF8 -NoNewline
                    $analyzeArgs = @('/ErrorStdOut', $analyzeCliPath, $analyzeCodePath, $analyzeResultPath)
                    $analyzeProcess = Start-Process -FilePath $ahk -ArgumentList $analyzeArgs `
                    -PassThru -NoNewWindow `
                    -RedirectStandardOutput $analyzeStdoutPath -RedirectStandardError $analyzeStderrPath

                    $analyzeTimedOut = $false
                    try
                    {
                        Wait-Process -Id $analyzeProcess.Id -Timeout $EvalTimeoutSeconds
                    }
                    catch
                    {
                        $analyzeTimedOut = $true
                        Stop-Process -Id $analyzeProcess.Id -Force -ErrorAction SilentlyContinue
                    }

                    $analyzeStdout = if (Test-Path -LiteralPath $analyzeStdoutPath)
                    {
                        Get-Content -LiteralPath $analyzeStdoutPath -Raw
                    }
                    else
                    {
                        ''
                    }
                    $analyzeStderr = if (Test-Path -LiteralPath $analyzeStderrPath)
                    {
                        Get-Content -LiteralPath $analyzeStderrPath -Raw
                    }
                    else
                    {
                        ''
                    }

                    if ($analyzeTimedOut)
                    {
                        Write-DiagnosticLog "/analyze response status=504 reason=timeout"
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = "Analyze timed out after $EvalTimeoutSeconds second(s)" } -StatusCode 504
                        continue
                    }

                    $analyzeExitCode = $null
                    try
                    {
                        $analyzeProcess.Refresh()
                        $analyzeExitCode = $analyzeProcess.ExitCode
                    }
                    catch
                    {
                        $analyzeExitCode = $null
                    }

                    if ($null -ne $analyzeExitCode -and $analyzeExitCode -ne 0)
                    {
                        Write-DiagnosticLog ("/analyze backend exitCode=" + $analyzeExitCode + " stdout='" + (Format-LogText -Text $analyzeStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $analyzeStderr -MaxLength 500) + "'")
                        $details = if ([string]::IsNullOrWhiteSpace($analyzeStderr))
                        {
                            if ([string]::IsNullOrWhiteSpace($analyzeStdout))
                            {
                                "Analyze backend failed with exit code $analyzeExitCode."
                            }
                            else
                            {
                                $analyzeStdout.Trim()
                            }
                        }
                        else
                        {
                            $analyzeStderr.Trim()
                        }
                        Write-DiagnosticLog ("/analyze response status=500 body='" + (Format-LogText -Text $details -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = $details } -StatusCode 500
                        continue
                    }

                    if (-not (Test-Path -LiteralPath $analyzeResultPath))
                    {
                        Write-DiagnosticLog ("/analyze response status=500 reason=missing-output stdout='" + (Format-LogText -Text $analyzeStdout -MaxLength 500) + "' stderr='" + (Format-LogText -Text $analyzeStderr -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Analyze backend produced no output.' } -StatusCode 500
                        continue
                    }

                    $analyzeResult = Get-Content -LiteralPath $analyzeResultPath -Raw
                    try
                    {
                        $parsedPayload = $analyzeResult | ConvertFrom-Json
                        $statusCode = if ($parsedPayload.ok) { 200 } else { 400 }
                        Write-DiagnosticLog ("/analyze response status=" + $statusCode + " body='" + (Format-LogText -Text $analyzeResult -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body $analyzeResult -StatusCode $statusCode
                    }
                    catch
                    {
                        Write-DiagnosticLog ("/analyze response status=500 reason=invalid-json body='" + (Format-LogText -Text $analyzeResult -MaxLength 500) + "'")
                        Write-JsonResponse -Context $context -Body @{
                            ok = $false
                            message = 'Analyze backend output was not valid JSON'
                            result = $analyzeResult
                            stdout = $analyzeStdout
                            stderr = $analyzeStderr
                        } -StatusCode 500
                    }
                    continue
                }
                finally
                {
                    foreach ($pathToRemove in @($analyzeCodePath, $analyzeResultPath, $analyzeStdoutPath, $analyzeStderrPath))
                    {
                        if (Test-Path -LiteralPath $pathToRemove)
                        {
                            Remove-Item -LiteralPath $pathToRemove -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }

            $codePath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-code-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $globalEnvPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-global-env-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $evalEnvPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-env-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $stdoutPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-stdout-" + [guid]::NewGuid().ToString('N') + '.txt')
            $resultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-result-" + [guid]::NewGuid().ToString('N') + '.json')
            $stderrPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-stderr-" + [guid]::NewGuid().ToString('N') + '.txt')

            try
            {
                Set-Content -LiteralPath $codePath -Value $code -Encoding UTF8 -NoNewline
                Set-Content -LiteralPath $globalEnvPath -Value $globalEnv -Encoding UTF8 -NoNewline
                Set-Content -LiteralPath $evalEnvPath -Value $evalEnv -Encoding UTF8 -NoNewline
                $argumentList = @('/ErrorStdOut', $evalCliPath, $codePath, $resultPath, $globalEnvPath, $evalEnvPath)
                $process = Start-Process -FilePath $ahk -ArgumentList $argumentList `
                -PassThru -NoNewWindow `
                -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath

                $timedOut = $false
                try
                {
                    Wait-Process -Id $process.Id -Timeout $EvalTimeoutSeconds
                }
                catch
                {
                    $timedOut = $true
                    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                }

                $stdout = if (Test-Path -LiteralPath $stdoutPath)
                {
                    Get-Content -LiteralPath $stdoutPath -Raw
                }
                else
                {
                    ''
                }
                $result = if (Test-Path -LiteralPath $resultPath)
                {
                    Get-Content -LiteralPath $resultPath -Raw
                }
                else
                {
                    ''
                }
                $stderr = if (Test-Path -LiteralPath $stderrPath)
                {
                    Get-Content -LiteralPath $stderrPath -Raw
                }
                else
                {
                    ''
                }

                if ($timedOut)
                {
                    Write-JsonResponse -Context $context -Body @{
                        ok = $false
                        message = "Evaluation timed out after $EvalTimeoutSeconds second(s)"
                        stdout = $stdout
                        stderr = $stderr
                    } -StatusCode 504
                    continue
                }

                if ( [string]::IsNullOrWhiteSpace($result))
                {
                    Write-JsonResponse -Context $context -Body @{
                        ok = $false
                        message = 'Evaluation backend produced no output'
                        exitCode = $process.ExitCode
                        stdout = $stdout
                        stderr = $stderr
                    } -StatusCode 500
                    continue
                }

                try
                {
                    $null = $result | ConvertFrom-Json
                    Write-JsonResponse -Context $context -Body $result -StatusCode 200
                }
                catch
                {
                    Write-JsonResponse -Context $context -Body @{
                        ok = $false
                        message = 'Evaluation backend output was not valid JSON'
                        result = $result
                        stdout = $stdout
                        stderr = $stderr
                        exitCode = $process.ExitCode
                    } -StatusCode 500
                }
            }
            finally
            {
                foreach ($pathToRemove in @($codePath, $globalEnvPath, $evalEnvPath, $stdoutPath, $resultPath, $stderrPath))
                {
                    if (Test-Path -LiteralPath $pathToRemove)
                    {
                        Remove-Item -LiteralPath $pathToRemove -Force -ErrorAction SilentlyContinue
                    }
                }
            }
        }
        else
        {
            Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Route not found' } -StatusCode 404
            continue
        }
    }
}
catch
{
    Write-Host "`nFATAL CRASH:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host "Line: $( $_.InvocationInfo.ScriptLineNumber )" -ForegroundColor Yellow
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkYellow
}
finally
{
    if ($listener.IsListening)
    {
        $listener.Stop()
    }
    $listener.Close()
}




