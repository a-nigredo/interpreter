param(
    [int]$Port = 8765,
    [string]$AutoHotkeyPath,
    [int]$EvalTimeoutSeconds = 10
)

$ErrorActionPreference = 'Stop'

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

$ahk = Resolve-AutoHotkeyPath -Candidate $AutoHotkeyPath
$evalCliPath = Join-Path $PSScriptRoot 'EvalCli.ahk'
if (-not (Test-Path -LiteralPath $evalCliPath -PathType Leaf))
{
    throw "EvalCli script was not found: $evalCliPath"
}

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()

Write-Host "Interpreter server is running at http://127.0.0.1:$Port"
Write-Host "Press Ctrl+C to stop."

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
        elseif ($request.HttpMethod -ne 'POST' -or $path -eq '/eval')
        {
            $reader = [System.IO.StreamReader]::new($request.InputStream, $request.ContentEncoding)
            $rawBody = $reader.ReadToEnd()
            $reader.Close()

            $code = $null
            $initialBindings = ''
            $evalBindings = ''
            if ( [string]::IsNullOrWhiteSpace($rawBody))
            {
                Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Request body is empty' } -StatusCode 400
                continue
            }

            try
            {
                $payload = $rawBody | ConvertFrom-Json
                $code = $payload.code
                if ($payload.PSObject.Properties.Name -contains 'initialBindings' -and $null -ne $payload.initialBindings)
                {
                    $initialBindings = [string]$payload.initialBindings
                }
                if ($payload.PSObject.Properties.Name -contains 'evalBindings' -and $null -ne $payload.evalBindings)
                {
                    $evalBindings = [string]$payload.evalBindings
                }
            }
            catch
            {
                $code = $rawBody
            }

            if ( [string]::IsNullOrWhiteSpace($code))
            {
                Write-JsonResponse -Context $context -Body @{ ok = $false; message = 'Missing code field' } -StatusCode 400
                continue
            }

            $codePath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-code-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $initialBindingsPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-init-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $evalBindingsPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-bindings-" + [guid]::NewGuid().ToString('N') + '.lisp')
            $stdoutPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-stdout-" + [guid]::NewGuid().ToString('N') + '.txt')
            $resultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-result-" + [guid]::NewGuid().ToString('N') + '.json')
            $stderrPath = Join-Path ([System.IO.Path]::GetTempPath()) ("eval-stderr-" + [guid]::NewGuid().ToString('N') + '.txt')

            try
            {
                Set-Content -LiteralPath $codePath -Value $code -Encoding UTF8 -NoNewline
                Set-Content -LiteralPath $initialBindingsPath -Value $initialBindings -Encoding UTF8 -NoNewline
                Set-Content -LiteralPath $evalBindingsPath -Value $evalBindings -Encoding UTF8 -NoNewline
                $argumentList = @('/ErrorStdOut', $evalCliPath, $codePath, $resultPath, $initialBindingsPath, $evalBindingsPath)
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
                foreach ($pathToRemove in @($codePath, $initialBindingsPath, $evalBindingsPath, $stdoutPath, $resultPath, $stderrPath))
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



