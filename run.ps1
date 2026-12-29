& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'

    $ScriptUrl  = 'https://raw.githubusercontent.com/tranquangthinh093-art/WinGet-App-Manager/main/WinGetAppManager.ps1'
    $WorkDir    = Join-Path $env:TEMP 'WinGetAppManager'
    $TargetFile = Join-Path $WorkDir 'WinGetAppManager.ps1'

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}

    if (-not (Test-Path -LiteralPath $WorkDir)) {
        New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    }

    Write-Host '[WinGet App Manager] Downloading latest script...' -ForegroundColor Cyan

    try {
        Invoke-WebRequest -Uri $ScriptUrl -OutFile $TargetFile -UseBasicParsing
    } catch {
        Write-Host "[ERROR] Failed to download script: $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    if (-not (Test-Path -LiteralPath $TargetFile) -or ((Get-Item -LiteralPath $TargetFile).Length -eq 0)) {
        Write-Host '[ERROR] Downloaded file is empty.' -ForegroundColor Red
        return
    }

    Unblock-File -LiteralPath $TargetFile -ErrorAction SilentlyContinue

    $HostExe = $null
    try {
        $HostExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    } catch {}

    if ([string]::IsNullOrWhiteSpace($HostExe) -or $HostExe -notmatch '(?i)(powershell|pwsh)\.exe$') {
        $HostExe = 'powershell.exe'
    }

    Write-Host '[WinGet App Manager] Launching...' -ForegroundColor Green

    $ArgList = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$TargetFile`""
    Start-Process -FilePath $HostExe -ArgumentList $ArgList
}
