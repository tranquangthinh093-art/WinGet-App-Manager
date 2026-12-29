#Requires -Version 5.1
param(
    [switch]$SkipRuntimeSelect
)

function Get-InstalledPowerShell7 {
    $candidates = New-Object System.Collections.Generic.List[string]
    $fixedPaths = @(
        (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
        (Join-Path $env:ProgramFiles "PowerShell\7-preview\pwsh.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "PowerShell\7\pwsh.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "PowerShell\7-preview\pwsh.exe"),
        (Join-Path $env:USERPROFILE "scoop\apps\pwsh\current\pwsh.exe"),
        (Join-Path $env:USERPROFILE "scoop\apps\pwsh-preview\current\pwsh.exe"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\Microsoft.PowerShellPreview_8wekyb3d8bbwe\pwsh.exe")
    )

    foreach ($p in $fixedPaths) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            $candidates.Add($p)
        }
    }

    foreach ($cmd in (Get-Command pwsh -All -ErrorAction SilentlyContinue)) {
        if ($cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
            $candidates.Add($cmd.Source)
        }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $stable  = $null
    $preview = $null

    foreach ($exe in $candidates) {
        try {
            $norm = [System.IO.Path]::GetFullPath($exe)
        } catch {
            continue
        }
        if (-not $seen.Add($norm)) { continue }

        $verStr = ""
        try {
            $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($norm)
            $verStr = "$($vi.ProductVersion)".Trim()
        } catch {}

        if ([string]::IsNullOrWhiteSpace($verStr)) {
            try {
                $outVer = & $norm -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()' 2>$null | Select-Object -First 1
                if ($outVer) { $verStr = "$outVer".Trim() }
            } catch {}
        }

        if ($verStr -match '^(\d+)\.') {
            if ([int]$Matches[1] -lt 7) { continue }
        } elseif ($norm -notmatch '(?i)pwsh\.exe$') {
            continue
        }

        $cleanVer = ($verStr -split '[\s\+]')[0]
        if ([string]::IsNullOrWhiteSpace($cleanVer)) { $cleanVer = "7.x" }

        $isPreview = ($verStr -match '(?i)(preview|rc|alpha|beta)') -or ($norm -match '(?i)(7-preview|pwsh-preview|PowerShellPreview)')
        $entry = [PSCustomObject]@{
            Type    = if ($isPreview) { "Preview" } else { "Stable" }
            Version = $cleanVer
            Path    = $norm
        }

        if ($isPreview) {
            if (-not $preview) { $preview = $entry }
        } else {
            if (-not $stable) { $stable = $entry }
        }
    }

    return [PSCustomObject]@{
        Stable  = $stable
        Preview = $preview
    }
}

function Invoke-RelaunchScript {
    param(
        [Parameter(Mandatory)][string]$ExecutablePath,
        [switch]$KeepRuntime
    )

    if (-not $PSCommandPath) { return $false }

    $argList = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
    if ($KeepRuntime) {
        $argList += " -SkipRuntimeSelect"
    }
    Start-Process -FilePath $ExecutablePath -ArgumentList $argList
    return $true
}

# Ensure STA first (required for WPF dialogs & main GUI)
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    $currentExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if (Invoke-RelaunchScript -ExecutablePath $currentExe -KeepRuntime:$SkipRuntimeSelect) {
        exit
    } else {
        Write-Host "[ERROR] WPF GUI requires PowerShell to run in STA mode." -ForegroundColor Red
        exit 1
    }
}

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Auto-detect & switch to PowerShell 7 / Preview if currently on PS 5.1
if (-not $SkipRuntimeSelect -and $PSVersionTable.PSVersion.Major -lt 7) {
    $ps7Info = Get-InstalledPowerShell7

    if ($ps7Info.Stable -and $ps7Info.Preview) {
        if ($PSCommandPath) {
            Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
            if (-not ('WinGetDwmHelper' -as [type])) {
                Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinGetDwmHelper {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
"@ -ErrorAction SilentlyContinue
            }

            [xml]$pickerXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Select PowerShell Runtime"
        Width="440" Height="270"
        ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen"
        Background="#09090B" Foreground="#FAFAFA"
        FontFamily="Segoe UI Variable Text, Segoe UI">
    <Grid Margin="22">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" Margin="0,0,0,18">
            <TextBlock Text="Choose PowerShell Runtime" FontSize="17" FontWeight="SemiBold" Foreground="#FAFAFA"/>
            <TextBlock Text="Both PowerShell 7 and Preview were detected on this machine." FontSize="12.5" Foreground="#71717A" Margin="0,4,0,0" TextWrapping="Wrap"/>
        </StackPanel>

        <StackPanel Grid.Row="1" VerticalAlignment="Center">
            <Button x:Name="btnPickStable" Height="38" Margin="0,0,0,8" Background="#FAFAFA" Foreground="#09090B" BorderThickness="0" FontWeight="SemiBold" Cursor="Hand">
                <Button.Template>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#E4E4E7"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Button.Template>
            </Button>

            <Button x:Name="btnPickPreview" Height="38" Margin="0,0,0,8" Background="#18181B" Foreground="#FAFAFA" BorderBrush="#27272A" BorderThickness="1" FontWeight="Medium" Cursor="Hand">
                <Button.Template>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#27272A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Button.Template>
            </Button>

            <Button x:Name="btnPick51" Height="34" Background="Transparent" Foreground="#71717A" BorderThickness="0" FontSize="12" Cursor="Hand" Content="Continue with Windows PowerShell 5.1">
                <Button.Template>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Foreground" Value="#A1A1AA"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Button.Template>
            </Button>
        </StackPanel>
    </Grid>
</Window>
"@
            $pickerReader = New-Object System.Xml.XmlNodeReader $pickerXaml
            $pickerWin = [Windows.Markup.XamlReader]::Load($pickerReader)
            $pickerWin.Add_SourceInitialized({
                try {
                    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $pickerWin).Handle
                    $dark = 1
                    [void][WinGetDwmHelper]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
                    [void][WinGetDwmHelper]::DwmSetWindowAttribute($hwnd, 19, [ref]$dark, 4)
                } catch {}
            })

            $btnPickStable  = $pickerWin.FindName("btnPickStable")
            $btnPickPreview = $pickerWin.FindName("btnPickPreview")
            $btnPick51      = $pickerWin.FindName("btnPick51")

            $btnPickStable.Content  = "PowerShell 7  (v$($ps7Info.Stable.Version))"
            $btnPickPreview.Content = "PowerShell 7 Preview  (v$($ps7Info.Preview.Version))"

            $script:SelectedPwshPath = $null
            $btnPickStable.Add_Click({
                $script:SelectedPwshPath = $ps7Info.Stable.Path
                $pickerWin.Close()
            })
            $btnPickPreview.Add_Click({
                $script:SelectedPwshPath = $ps7Info.Preview.Path
                $pickerWin.Close()
            })
            $btnPick51.Add_Click({
                $script:SelectedPwshPath = $null
                $pickerWin.Close()
            })

            $pickerWin.ShowDialog() | Out-Null

            if ($script:SelectedPwshPath) {
                if (Invoke-RelaunchScript -ExecutablePath $script:SelectedPwshPath -KeepRuntime) {
                    exit
                }
            }
        }
    } elseif ($ps7Info.Stable) {
        if (Invoke-RelaunchScript -ExecutablePath $ps7Info.Stable.Path -KeepRuntime) {
            exit
        }
    } elseif ($ps7Info.Preview) {
        if (Invoke-RelaunchScript -ExecutablePath $ps7Info.Preview.Path -KeepRuntime) {
            exit
        }
    }
    # Neither PS 7 nor Preview found (or user chose 5.1) -> continue on PowerShell 5.1
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

if (-not ('WinGetDwmHelper' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinGetDwmHelper {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
"@ -ErrorAction SilentlyContinue
}

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    [System.Windows.MessageBox]::Show(
        "'winget' was not found on your system.`nPlease install or update 'App Installer' from the Microsoft Store.",
        "WinGet App Manager",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Error
    ) | Out-Null
    exit 1
}

$CuratedApps = @(
    [PSCustomObject]@{ Category = "AI";           Name = "Cursor AI IDE";                Id = "Anysphere.Cursor";                      Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Windsurf AI IDE";              Id = "Codeium.Windsurf";                      Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Claude Desktop";               Id = "Anthropic.Claude";                      Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Claude Code CLI";              Id = "Anthropic.ClaudeCode";                  Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "ChatGPT Desktop";              Id = "9PLM9XGG6VKS";                          Source = "msstore" }
    [PSCustomObject]@{ Category = "AI";           Name = "GitHub Copilot CLI";           Id = "GitHub.Copilot";                        Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Ollama";                       Id = "Ollama.Ollama";                         Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "LM Studio";                    Id = "ElementLabs.LMStudio";                  Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Jan Local AI";                 Id = "Jan.Jan";                               Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Open WebUI Desktop";           Id = "OpenWebUI.OpenWebUI";                   Source = "winget" }
    [PSCustomObject]@{ Category = "AI";           Name = "Upscayl AI Upscaler";          Id = "Upscayl.Upscayl";                       Source = "winget" }

    [PSCustomObject]@{ Category = "Development";  Name = "Visual Studio Code";           Id = "Microsoft.VisualStudioCode";            Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Visual Studio 2022 Community"; Id = "Microsoft.VisualStudio.2022.Community"; Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "JetBrains Toolbox";            Id = "JetBrains.Toolbox";                     Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Neovim";                       Id = "Neovim.Neovim";                         Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Git";                          Id = "Git.Git";                               Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "GitHub CLI";                   Id = "GitHub.cli";                            Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "GitHub Desktop";               Id = "GitHub.GitHubDesktop";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "PowerShell 7";                 Id = "Microsoft.PowerShell";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Windows Terminal";             Id = "Microsoft.WindowsTerminal";             Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Warp Terminal";                Id = "Warp.Warp";                             Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Oh My Posh";                   Id = "JanDeDobbeleer.OhMyPosh";               Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "WSL (Windows Subsystem Linux)";Id = "Microsoft.WSL";                         Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Docker Desktop";               Id = "Docker.DockerDesktop";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Node.js LTS";                  Id = "OpenJS.NodeJS.LTS";                     Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Python 3.13";                  Id = "Python.Python.3.13";                    Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Go Language";                  Id = "GoLang.Go";                             Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Rust (Rustup)";                Id = "Rustlang.Rustup";                       Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = ".NET SDK 10";                  Id = "Microsoft.DotNet.SDK.10";               Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Microsoft OpenJDK 21";         Id = "Microsoft.OpenJDK.21";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Postman";                      Id = "Postman.Postman";                       Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "Bruno API Client";             Id = "Bruno.Bruno";                           Source = "winget" }
    [PSCustomObject]@{ Category = "Development";  Name = "DBeaver Community";            Id = "dbeaver.dbeaver";                       Source = "winget" }

    [PSCustomObject]@{ Category = "Browser";      Name = "Google Chrome";                Id = "Google.Chrome";                         Source = "winget" }
    [PSCustomObject]@{ Category = "Browser";      Name = "Mozilla Firefox";              Id = "Mozilla.Firefox";                       Source = "winget" }
    [PSCustomObject]@{ Category = "Browser";      Name = "Brave Browser";                Id = "Brave.Brave";                           Source = "winget" }
    [PSCustomObject]@{ Category = "Browser";      Name = "Zen Browser";                  Id = "Zen-Team.Zen-Browser";                  Source = "winget" }

    [PSCustomObject]@{ Category = "Utilities";    Name = "7-Zip";                        Id = "7zip.7zip";                             Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "WinRAR";                       Id = "RARLab.WinRAR";                         Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "PowerToys";                    Id = "Microsoft.PowerToys";                   Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "Everything Search";            Id = "voidtools.Everything";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "WizTree Disk Analyzer";        Id = "AntibodySoftware.WizTree";              Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "QuickLook";                    Id = "QL-Win.QuickLook";                      Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "LocalSend";                    Id = "LocalSend.LocalSend";                   Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "EarTrumpet";                   Id = "File-New-Project.EarTrumpet";           Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "Revo Uninstaller";             Id = "RevoUninstaller.RevoUninstaller";       Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "Rufus";                        Id = "Rufus.Rufus";                           Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "Bitwarden";                    Id = "Bitwarden.Bitwarden";                   Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "Notepad++";                    Id = "Notepad++.Notepad++";                   Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "ShareX";                       Id = "ShareX.ShareX";                         Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "ScreenToGif";                  Id = "NickeManarin.ScreenToGif";              Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "EVKey";                        Id = "lamquangminh.EVKey";                    Source = "winget" }
    [PSCustomObject]@{ Category = "Utilities";    Name = "UniKey";                       Id = "UniKey.UniKey";                         Source = "winget" }

    [PSCustomObject]@{ Category = "Office/Notes"; Name = "LibreOffice";                  Id = "TheDocumentFoundation.LibreOffice";     Source = "winget" }
    [PSCustomObject]@{ Category = "Office/Notes"; Name = "ONLYOFFICE Desktop Editors";   Id = "ONLYOFFICE.DesktopEditors";             Source = "winget" }
    [PSCustomObject]@{ Category = "Office/Notes"; Name = "SumatraPDF";                   Id = "SumatraPDF.SumatraPDF";                 Source = "winget" }
    [PSCustomObject]@{ Category = "Office/Notes"; Name = "Obsidian";                     Id = "Obsidian.Obsidian";                     Source = "winget" }
    [PSCustomObject]@{ Category = "Office/Notes"; Name = "Notion";                       Id = "Notion.Notion";                         Source = "winget" }

    [PSCustomObject]@{ Category = "Media";        Name = "VLC Media Player";             Id = "VideoLAN.VLC";                          Source = "winget" }
    [PSCustomObject]@{ Category = "Media";        Name = "Spotify";                      Id = "Spotify.Spotify";                       Source = "winget" }
    [PSCustomObject]@{ Category = "Media";        Name = "OBS Studio";                   Id = "OBSProject.OBSStudio";                  Source = "winget" }
    [PSCustomObject]@{ Category = "Media";        Name = "Paint.NET";                    Id = "dotPDN.PaintDotNet";                    Source = "winget" }
    [PSCustomObject]@{ Category = "Media";        Name = "Audacity";                     Id = "Audacity.Audacity";                     Source = "winget" }

    [PSCustomObject]@{ Category = "Social";       Name = "Zalo";                         Id = "VNGCorp.Zalo";                          Source = "winget" }
    [PSCustomObject]@{ Category = "Social";       Name = "Telegram Desktop";             Id = "Telegram.TelegramDesktop";              Source = "winget" }
    [PSCustomObject]@{ Category = "Social";       Name = "Discord";                      Id = "Discord.Discord";                       Source = "winget" }
    [PSCustomObject]@{ Category = "Social";       Name = "Zoom";                         Id = "Zoom.Zoom";                             Source = "winget" }
)

function Invoke-WingetTable {
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $rawLines = & winget @Arguments 2>$null
    $cleanLines = foreach ($line in $rawLines) {
        $str = "$line"
        $str = $str -replace '\x1b\[[0-9;?]*[A-Za-z]', ''
        if ($str -match "`r") {
            $parts = $str -split "`r" | Where-Object { $_ -match '\S' }
            $str = if ($parts) { $parts[-1] } else { "" }
        }
        if (-not [string]::IsNullOrWhiteSpace($str)) {
            $str
        }
    }

    if (-not $cleanLines) { return @() }

    $sepIndex = -1
    for ($i = 0; $i -lt $cleanLines.Count; $i++) {
        if ($cleanLines[$i] -match '^\s*-{15,}\s*$') {
            $sepIndex = $i
            break
        }
    }

    if ($sepIndex -lt 1) { return @() }

    $headerLine = $cleanLines[$sepIndex - 1]
    $colMatches = [regex]::Matches($headerLine, '(?:^|\s{2,})(\S+(?:\s\S+)*?)(?=\s{2,}|$)')
    if ($colMatches.Count -lt 2) { return @() }

    $cols = foreach ($m in $colMatches) {
        [PSCustomObject]@{
            Header = $m.Groups[1].Value.Trim()
            Index  = $m.Groups[1].Index
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    for ($i = ($sepIndex + 1); $i -lt $cleanLines.Count; $i++) {
        $row = $cleanLines[$i]
        if ($row -match '^\s*-{10,}\s*$') { break }
        if (($i + 1 -lt $cleanLines.Count) -and ($cleanLines[$i + 1] -match '^\s*-{10,}\s*$')) { break }

        $obj = [ordered]@{ IsSelected = $false }

        for ($c = 0; $c -lt $cols.Count; $c++) {
            $start = $cols[$c].Index
            if ($start -ge $row.Length) {
                $val = ""
            } elseif ($c -eq ($cols.Count - 1)) {
                $val = $row.Substring($start).Trim()
            } else {
                $nextStart = $cols[$c + 1].Index
                $len = [Math]::Min($nextStart, $row.Length) - $start
                $val = if ($len -gt 0) { $row.Substring($start, $len).Trim() } else { "" }
            }

            $propName = switch ($c) {
                0 { "Name" }
                1 { "Id" }
                2 { "Version" }
                default { $cols[$c].Header }
            }
            $obj[$propName] = $val

            if (($c -eq ($cols.Count - 1)) -and ($val -match '^(winget|msstore)$') -and (-not $obj.Contains("Source"))) {
                $obj["Source"] = $val
            }
        }

        if (-not $obj.Contains("Available")) { $obj["Available"] = "" }
        if (-not $obj.Contains("Source"))    { $obj["Source"]    = "" }

        $idVal  = $obj["Id"]
        $verVal = $obj["Version"]
        if (-not [string]::IsNullOrWhiteSpace($idVal) -and
            $idVal -notmatch '\s' -and
            $idVal -notmatch '^-{2,}$' -and
            $idVal -ne $cols[1].Header -and
            -not [string]::IsNullOrWhiteSpace($verVal) -and
            $verVal -ne $cols[2].Header) {
            $results.Add([PSCustomObject]$obj)
        }
    }

    return $results
}

function Resolve-WingetPackageId {
    param(
        [Parameter(Mandatory)]
        [psobject]$Package
    )

    $id = "$($Package.Id)".Trim()
    $ellipsis = [char]0x2026
    if (-not $id.EndsWith($ellipsis)) {
        return $id
    }

    $prefix = $id.TrimEnd($ellipsis)
    if ([string]::IsNullOrWhiteSpace($prefix)) {
        return $null
    }

    $hasSource = $Package.PSObject.Properties["Source"] -and -not [string]::IsNullOrWhiteSpace($Package.Source)
    $name = if ($Package.PSObject.Properties["Name"]) { "$($Package.Name)".Trim() } else { "" }

    if (-not [string]::IsNullOrWhiteSpace($name) -and -not $name.EndsWith($ellipsis)) {
        $showArgs = @("show", "--name", $name, "-e", "--accept-source-agreements")
        if ($hasSource) { $showArgs += @("--source", $Package.Source) }
        $showLines = & winget @showArgs 2>$null
        foreach ($line in $showLines) {
            if ("$line" -match '\[([^\[\]]+)\]\s*$') {
                $candidate = $Matches[1].Trim()
                if ($candidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $candidate
                }
            }
        }
    }

    if (-not $id.StartsWith("ARP\", [System.StringComparison]::OrdinalIgnoreCase) -and
        -not $id.StartsWith("MSIX\", [System.StringComparison]::OrdinalIgnoreCase)) {
        $tempJson = Join-Path ([System.IO.Path]::GetTempPath()) ("wg-resolve-" + [guid]::NewGuid().ToString("N") + ".json")
        try {
            & winget export -o $tempJson --accept-source-agreements 2>$null | Out-Null
            if (Test-Path $tempJson) {
                $exportData = Get-Content -Path $tempJson -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($src in $exportData.Sources) {
                    foreach ($p in $src.Packages) {
                        if ($p.PackageIdentifier -and $p.PackageIdentifier.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                            return $p.PackageIdentifier
                        }
                    }
                }
            }
        } catch {
            # Ignore fallback failure
        } finally {
            if (Test-Path $tempJson) {
                Remove-Item -Path $tempJson -Force -ErrorAction SilentlyContinue
            }
        }
    }

    return $null
}

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinGet App Manager"
        Height="760" Width="1140" MinHeight="620" MinWidth="920"
        WindowStartupLocation="CenterScreen"
        Background="#09090B" Foreground="#FAFAFA"
        FontFamily="Segoe UI Variable Text, Segoe UI">

    <Window.Resources>
        <Style TargetType="ScrollBar">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="Transparent">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border Background="#27272A" CornerRadius="3.5" Margin="1"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Height" Value="7"/>
                    <Setter Property="MinHeight" Value="7"/>
                    <Setter Property="Width" Value="Auto"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="Button">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#27272A"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#3F3F46"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryCta" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#FAFAFA"/>
            <Setter Property="Foreground" Value="#09090B"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#E4E4E7"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.82"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.35"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DangerSubtle" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#2A1215"/>
            <Setter Property="BorderBrush" Value="#7F1D1D"/>
            <Setter Property="Foreground" Value="#FCA5A5"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#450A0A"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.35"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#A1A1AA"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="box" Width="16" Height="16" CornerRadius="4" Background="#18181B" BorderBrush="#3F3F46" BorderThickness="1" VerticalAlignment="Center">
                                <Path x:Name="tick" Data="M 3.5,8 L 6.5,11 L 12.5,4.5" Stroke="#09090B" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter x:Name="cp" Margin="8,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="Content" Value="{x:Null}">
                                <Setter TargetName="cp" Property="Margin" Value="0"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="Background" Value="#FAFAFA"/>
                                <Setter TargetName="box" Property="BorderBrush" Value="#FAFAFA"/>
                                <Setter TargetName="tick" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="box" Property="BorderBrush" Value="#71717A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="TextBox">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#FAFAFA"/>
            <Setter Property="CaretBrush" Value="#FAFAFA"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="2,0" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsFocused" Value="True">
                                <Setter TargetName="bd" Property="BorderBrush" Value="#52525B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#27272A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBox">
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}" Focusable="False">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="bd" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="10,7">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="16"/>
                                                </Grid.ColumnDefinitions>
                                                <TextBlock Grid.Column="1" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#71717A" VerticalAlignment="Center" HorizontalAlignment="Right"/>
                                            </Grid>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="bd" Property="BorderBrush" Value="#3F3F46"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" Margin="11,0,26,0" VerticalAlignment="Center"/>
                            <Popup Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border MinWidth="{TemplateBinding ActualWidth}" Margin="0,4,0,0" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6">
                                    <ScrollViewer MaxHeight="240">
                                        <ItemsPresenter/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="NavItem" TargetType="RadioButton">
            <Setter Property="Foreground" Value="#A1A1AA"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Margin" Value="0,0,0,3"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="11,9">
                            <Grid>
                                <Border x:Name="pill" Width="3" Height="14" CornerRadius="1.5" Background="#FAFAFA" HorizontalAlignment="Left" Margin="-11,0,0,0" Visibility="Collapsed"/>
                                <ContentPresenter VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#18181B"/>
                                <Setter Property="Foreground" Value="#FAFAFA"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#18181B"/>
                                <Setter TargetName="pill" Property="Visibility" Value="Visible"/>
                                <Setter Property="Foreground" Value="#FAFAFA"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="TabItem">
            <Setter Property="Visibility" Value="Collapsed"/>
        </Style>

        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="#111114"/>
            <Setter Property="Foreground" Value="#E4E4E7"/>
            <Setter Property="RowBackground" Value="#111114"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HorizontalGridLinesBrush" Value="#1F1F24"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="RowHeight" Value="38"/>
            <Setter Property="FontSize" Value="12.5"/>
        </Style>

        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="#111114"/>
            <Setter Property="Foreground" Value="#71717A"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Padding" Value="10,10"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
        </Style>

        <Style TargetType="DataGridRow">
            <Setter Property="Background" Value="#111114"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#18181D"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="DataGridCell">
            <Setter Property="Padding" Value="10,0"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DataGridCell">
                        <Border Padding="{TemplateBinding Padding}" Background="{TemplateBinding Background}">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#1E1E24"/>
                    <Setter Property="Foreground" Value="#FAFAFA"/>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="225"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <!-- LEFT SIDEBAR -->
        <Border Grid.Column="0" Background="#09090B" BorderBrush="#1F1F24" BorderThickness="0,0,1,0" Padding="14,18">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <StackPanel Grid.Row="0" Margin="6,0,0,22">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <Border Width="24" Height="24" CornerRadius="6" Background="#FAFAFA" Margin="0,0,10,0">
                            <TextBlock Text="&#xE7B8;" FontFamily="Segoe MDL2 Assets" Foreground="#09090B" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <TextBlock Text="WinGet" FontSize="16" FontWeight="SemiBold" Foreground="#FAFAFA" VerticalAlignment="Center"/>
                    </StackPanel>
                    <TextBlock Text="Package Manager" FontSize="11.5" Foreground="#71717A" Margin="34,1,0,0"/>
                </StackPanel>

                <StackPanel Grid.Row="1">
                    <TextBlock Text="LIBRARY" FontSize="10.5" FontWeight="SemiBold" Foreground="#52525B" Margin="10,0,0,8"/>
                    <RadioButton x:Name="navCurated" Style="{StaticResource NavItem}" GroupName="Nav" IsChecked="True">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE71D;" FontFamily="Segoe MDL2 Assets" FontSize="13.5" Margin="0,0,10,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Curated Pack" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="navSearch" Style="{StaticResource NavItem}" GroupName="Nav">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="13.5" Margin="0,0,10,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Search &amp; Install" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>

                    <TextBlock Text="MAINTENANCE" FontSize="10.5" FontWeight="SemiBold" Foreground="#52525B" Margin="10,18,0,8"/>
                    <RadioButton x:Name="navUpdates" Style="{StaticResource NavItem}" GroupName="Nav">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" FontSize="13.5" Margin="0,0,10,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Updates" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="navInstalled" Style="{StaticResource NavItem}" GroupName="Nav">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" FontSize="13.5" Margin="0,0,10,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Installed Apps" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="navBackup" Style="{StaticResource NavItem}" GroupName="Nav">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE74E;" FontFamily="Segoe MDL2 Assets" FontSize="13.5" Margin="0,0,10,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Backup &amp; Restore" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                </StackPanel>

                <StackPanel Grid.Row="2" Margin="4,0">
                    <Button x:Name="btnElevate" Content="Restart as Admin" Margin="0,0,0,12" Visibility="Collapsed"/>
                    <Border Background="#111114" BorderBrush="#1F1F24" BorderThickness="1" CornerRadius="6" Padding="10,8">
                        <StackPanel>
                            <TextBlock x:Name="txtWgVer" Text="WinGet ..." FontSize="11.5" Foreground="#A1A1AA"/>
                            <TextBlock x:Name="txtRole" Text="PS ..." FontSize="11" Foreground="#71717A" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>
                </StackPanel>
            </Grid>
        </Border>

        <!-- RIGHT WORKSPACE -->
        <Grid Grid.Column="1" Background="#111114">
            <Grid.RowDefinitions>
                <RowDefinition Height="*"/>
                <RowDefinition x:Name="logRow" Height="0"/>
                <RowDefinition Height="38"/>
            </Grid.RowDefinitions>

            <TabControl x:Name="tabMain" Grid.Row="0" Background="Transparent" BorderThickness="0" Padding="0">

                <!-- PAGE 1: CURATED PACK -->
                <TabItem>
                    <Grid Margin="24,20,24,16">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,16">
                            <StackPanel>
                                <TextBlock Text="Curated App Pack" FontSize="20" FontWeight="SemiBold" Foreground="#FAFAFA"/>
                                <TextBlock Text="Quickly deploy essential AI, development, and utility software." FontSize="12.5" Foreground="#71717A" Margin="0,3,0,0"/>
                            </StackPanel>
                            <Button x:Name="btnRefreshCurated" HorizontalAlignment="Right" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Refresh" VerticalAlignment="Center"/>
                                </StackPanel>
                            </Button>
                        </Grid>

                        <Grid Grid.Row="1" Margin="0,0,0,12">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="170"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox x:Name="txtCuratedSearch" Grid.Column="0" ToolTip="Filter by Name or Package ID" Margin="0,0,10,0"/>
                            <ComboBox x:Name="cmbCuratedCategory" Grid.Column="1" Margin="0,0,14,0"/>
                            <CheckBox x:Name="chkHideInstalled" Grid.Column="2" Content="Hide installed"/>
                        </Grid>

                        <DataGrid x:Name="dgCurated" Grid.Row="2">
                            <DataGrid.Columns>
                                <DataGridTemplateColumn Width="46">
                                    <DataGridTemplateColumn.CellTemplate>
                                        <DataTemplate>
                                            <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/>
                                        </DataTemplate>
                                    </DataGridTemplateColumn.CellTemplate>
                                </DataGridTemplateColumn>
                                <DataGridTextColumn Header="CATEGORY" Binding="{Binding Category}" Width="110" IsReadOnly="True" Foreground="#71717A"/>
                                <DataGridTextColumn Header="NAME" Binding="{Binding Name}" Width="230" IsReadOnly="True" FontWeight="Medium"/>
                                <DataGridTextColumn Header="PACKAGE ID" Binding="{Binding Id}" Width="*" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" Foreground="#A1A1AA" FontSize="12"/>
                                <DataGridTemplateColumn Header="STATUS" Width="130">
                                    <DataGridTemplateColumn.CellTemplate>
                                        <DataTemplate>
                                            <Border x:Name="badge" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="10" Padding="8,2" HorizontalAlignment="Left">
                                                <StackPanel Orientation="Horizontal">
                                                    <Ellipse x:Name="dot" Width="6" Height="6" Fill="#52525B" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                    <TextBlock x:Name="lbl" Text="{Binding Status}" Foreground="#71717A" FontSize="11.5" FontWeight="Medium"/>
                                                </StackPanel>
                                            </Border>
                                            <DataTemplate.Triggers>
                                                <DataTrigger Binding="{Binding Status}" Value="Installed">
                                                    <Setter TargetName="badge" Property="Background" Value="#052E16"/>
                                                    <Setter TargetName="badge" Property="BorderBrush" Value="#14532D"/>
                                                    <Setter TargetName="dot" Property="Fill" Value="#4ADE80"/>
                                                    <Setter TargetName="lbl" Property="Foreground" Value="#4ADE80"/>
                                                </DataTrigger>
                                            </DataTemplate.Triggers>
                                        </DataTemplate>
                                    </DataGridTemplateColumn.CellTemplate>
                                </DataGridTemplateColumn>
                            </DataGrid.Columns>
                        </DataGrid>

                        <Grid Grid.Row="3" Margin="0,12,0,0">
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
                                <Button x:Name="btnCuratedSelectAll" Content="Select Visible" Margin="0,0,8,0"/>
                                <Button x:Name="btnCuratedClear" Content="Clear" Margin="0,0,14,0"/>
                                <TextBlock x:Name="txtCuratedCount" Text="0 selected" Foreground="#71717A" VerticalAlignment="Center" FontSize="12.5"/>
                            </StackPanel>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                <CheckBox x:Name="chkCuratedSilent" Content="Silent mode" Margin="0,0,14,0"/>
                                <Button x:Name="btnCuratedInstall" Content="Install Selected" Style="{StaticResource PrimaryCta}"/>
                            </StackPanel>
                        </Grid>
                    </Grid>
                </TabItem>

                <!-- PAGE 2: SEARCH & INSTALL -->
                <TabItem>
                    <Grid Margin="24,20,24,16">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <StackPanel Grid.Row="0" Margin="0,0,0,16">
                            <TextBlock Text="Search &amp; Install" FontSize="20" FontWeight="SemiBold" Foreground="#FAFAFA"/>
                            <TextBlock Text="Search packages directly from the official WinGet &amp; Microsoft Store repositories." FontSize="12.5" Foreground="#71717A" Margin="0,3,0,0"/>
                        </StackPanel>

                        <Grid Grid.Row="1" Margin="0,0,0,12">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox x:Name="txtSearchQuery" Grid.Column="0" ToolTip="Type package name and press Enter" Margin="0,0,10,0"/>
                            <Button x:Name="btnSearchRun" Grid.Column="1" Content="Search" Style="{StaticResource PrimaryCta}"/>
                        </Grid>

                        <DataGrid x:Name="dgSearch" Grid.Row="2">
                            <DataGrid.Columns>
                                <DataGridTemplateColumn Width="46">
                                    <DataGridTemplateColumn.CellTemplate>
                                        <DataTemplate>
                                            <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/>
                                        </DataTemplate>
                                    </DataGridTemplateColumn.CellTemplate>
                                </DataGridTemplateColumn>
                                <DataGridTextColumn Header="NAME" Binding="{Binding Name}" Width="250" IsReadOnly="True" FontWeight="Medium"/>
                                <DataGridTextColumn Header="PACKAGE ID" Binding="{Binding Id}" Width="*" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" Foreground="#A1A1AA" FontSize="12"/>
                                <DataGridTextColumn Header="VERSION" Binding="{Binding Version}" Width="125" IsReadOnly="True" Foreground="#A1A1AA"/>
                                <DataGridTextColumn Header="SOURCE" Binding="{Binding Source}" Width="90" IsReadOnly="True" Foreground="#71717A"/>
                            </DataGrid.Columns>
                        </DataGrid>

                        <Grid Grid.Row="3" Margin="0,12,0,0">
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
                                <Button x:Name="btnSearchSelectAll" Content="Select All" Margin="0,0,8,0"/>
                                <Button x:Name="btnSearchClear" Content="Clear"/>
                            </StackPanel>
                            <Button x:Name="btnSearchInstall" Content="Install Selected" Style="{StaticResource PrimaryCta}" HorizontalAlignment="Right"/>
                        </Grid>
                    </Grid>
                </TabItem>

                <!-- PAGE 3: UPDATES -->
                <TabItem>
                    <Grid Margin="24,20,24,16">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,16">
                            <StackPanel>
                                <TextBlock Text="Available Updates" FontSize="20" FontWeight="SemiBold" Foreground="#FAFAFA"/>
                                <TextBlock Text="Close browsers, IDEs, or chat apps before upgrading to avoid locked files." FontSize="12.5" Foreground="#71717A" Margin="0,3,0,0"/>
                            </StackPanel>
                            <Button x:Name="btnCheckUpdates" Content="Check Updates" Style="{StaticResource PrimaryCta}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <DataGrid x:Name="dgUpdates" Grid.Row="1">
                            <DataGrid.Columns>
                                <DataGridTemplateColumn Width="46">
                                    <DataGridTemplateColumn.CellTemplate>
                                        <DataTemplate>
                                            <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/>
                                        </DataTemplate>
                                    </DataGridTemplateColumn.CellTemplate>
                                </DataGridTemplateColumn>
                                <DataGridTextColumn Header="NAME" Binding="{Binding Name}" Width="240" IsReadOnly="True" FontWeight="Medium"/>
                                <DataGridTextColumn Header="PACKAGE ID" Binding="{Binding Id}" Width="*" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" Foreground="#A1A1AA" FontSize="12"/>
                                <DataGridTextColumn Header="INSTALLED" Binding="{Binding Version}" Width="125" IsReadOnly="True" Foreground="#71717A"/>
                                <DataGridTextColumn Header="AVAILABLE" Binding="{Binding Available}" Width="125" IsReadOnly="True" Foreground="#4ADE80" FontWeight="SemiBold"/>
                            </DataGrid.Columns>
                        </DataGrid>

                        <Grid Grid.Row="2" Margin="0,12,0,0">
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
                                <Button x:Name="btnUpdatesSelectAll" Content="Select All" Margin="0,0,8,0"/>
                                <Button x:Name="btnUpdatesClear" Content="Clear"/>
                            </StackPanel>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                <Button x:Name="btnUpgradeAll" Content="Upgrade All" Margin="0,0,8,0"/>
                                <Button x:Name="btnUpgradeSelected" Content="Upgrade Selected" Style="{StaticResource PrimaryCta}"/>
                            </StackPanel>
                        </Grid>
                    </Grid>
                </TabItem>

                <!-- PAGE 4: INSTALLED & UNINSTALL -->
                <TabItem>
                    <Grid Margin="24,20,24,16">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,16">
                            <StackPanel>
                                <TextBlock Text="Installed Applications" FontSize="20" FontWeight="SemiBold" Foreground="#FAFAFA"/>
                                <TextBlock Text="Inspect packages installed on this machine and uninstall cleanly." FontSize="12.5" Foreground="#71717A" Margin="0,3,0,0"/>
                            </StackPanel>
                            <Button x:Name="btnLoadInstalled" Content="Load Installed" Style="{StaticResource PrimaryCta}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <TextBox x:Name="txtInstalledFilter" Grid.Row="1" ToolTip="Filter installed apps by Name or ID" Margin="0,0,0,12"/>

                        <DataGrid x:Name="dgInstalled" Grid.Row="2">
                            <DataGrid.Columns>
                                <DataGridTemplateColumn Width="46">
                                    <DataGridTemplateColumn.CellTemplate>
                                        <DataTemplate>
                                            <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center"/>
                                        </DataTemplate>
                                    </DataGridTemplateColumn.CellTemplate>
                                </DataGridTemplateColumn>
                                <DataGridTextColumn Header="NAME" Binding="{Binding Name}" Width="260" IsReadOnly="True" FontWeight="Medium"/>
                                <DataGridTextColumn Header="PACKAGE ID" Binding="{Binding Id}" Width="*" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" Foreground="#A1A1AA" FontSize="12"/>
                                <DataGridTextColumn Header="VERSION" Binding="{Binding Version}" Width="140" IsReadOnly="True" Foreground="#A1A1AA"/>
                                <DataGridTextColumn Header="SOURCE" Binding="{Binding Source}" Width="90" IsReadOnly="True" Foreground="#71717A"/>
                            </DataGrid.Columns>
                        </DataGrid>

                        <Grid Grid.Row="3" Margin="0,12,0,0">
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
                                <Button x:Name="btnInstalledSelectAll" Content="Select Visible" Margin="0,0,8,0"/>
                                <Button x:Name="btnInstalledClear" Content="Clear"/>
                            </StackPanel>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                <CheckBox x:Name="chkUninstallSilent" Content="Silent uninstall" Margin="0,0,14,0"/>
                                <Button x:Name="btnUninstallSelected" Content="Uninstall Selected" Style="{StaticResource DangerSubtle}"/>
                            </StackPanel>
                        </Grid>
                    </Grid>
                </TabItem>

                <!-- PAGE 5: BACKUP & RESTORE -->
                <TabItem>
                    <Grid Margin="24,20,24,16">
                        <StackPanel MaxWidth="660" HorizontalAlignment="Left" VerticalAlignment="Top">
                            <TextBlock Text="Backup &amp; Restore" FontSize="20" FontWeight="SemiBold" Foreground="#FAFAFA"/>
                            <TextBlock Text="Export your WinGet-managed packages to JSON or restore them on a fresh Windows install." FontSize="12.5" Foreground="#71717A" Margin="0,3,0,22"/>

                            <Border Background="#141418" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="20">
                                <StackPanel>
                                    <TextBlock Text="MANIFEST FILE PATH" FontSize="11" FontWeight="SemiBold" Foreground="#71717A" Margin="0,0,0,8"/>
                                    <Grid Margin="0,0,0,18">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBox x:Name="txtBackupPath" Grid.Column="0" FontFamily="Cascadia Mono, Consolas" FontSize="12" Margin="0,0,10,0"/>
                                        <Button x:Name="btnBrowseBackup" Grid.Column="1" Content="Browse..."/>
                                    </Grid>

                                    <StackPanel Orientation="Horizontal">
                                        <Button x:Name="btnExportJson" Content="Export to JSON" Style="{StaticResource PrimaryCta}" Margin="0,0,10,0"/>
                                        <Button x:Name="btnImportJson" Content="Import &amp; Restore"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                    </Grid>
                </TabItem>
            </TabControl>

            <!-- COLLAPSIBLE ACTIVITY CONSOLE -->
            <Border Grid.Row="1" Background="#09090B" BorderBrush="#1F1F24" BorderThickness="0,1,0,0" Padding="18,10">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <Grid Grid.Row="0" Margin="0,0,0,6">
                        <TextBlock Text="CONSOLE OUTPUT" Foreground="#71717A" FontWeight="SemiBold" FontSize="10.5" VerticalAlignment="Center"/>
                        <Button x:Name="btnClearLog" Content="Clear" Padding="8,2" FontSize="11" HorizontalAlignment="Right"/>
                    </Grid>
                    <TextBox x:Name="txtLog" Grid.Row="1"
                             Background="#09090B" Foreground="#A1A1AA" BorderThickness="0"
                             FontFamily="Cascadia Mono, Consolas" FontSize="11.5"
                             IsReadOnly="True" TextWrapping="Wrap"
                             VerticalScrollBarVisibility="Auto" AcceptsReturn="True"
                             VerticalContentAlignment="Top"/>
                </Grid>
            </Border>

            <!-- SLIM STATUS FOOTER -->
            <Border Grid.Row="2" Background="#09090B" BorderBrush="#1F1F24" BorderThickness="0,1,0,0" Padding="18,0">
                <Grid>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" HorizontalAlignment="Left">
                        <Ellipse x:Name="statusDot" Width="7" Height="7" Fill="#4ADE80" Margin="0,0,8,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="txtStatusBadge" Text="Ready" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center"/>
                        <ProgressBar x:Name="pbMain" Width="120" Height="3" Margin="14,0,0,0" IsIndeterminate="False" Visibility="Collapsed" Foreground="#FAFAFA" Background="#27272A" BorderThickness="0"/>
                    </StackPanel>

                    <Button x:Name="btnToggleLog" HorizontalAlignment="Right" VerticalAlignment="Center" Padding="10,4" FontSize="11.5">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE756;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,6,0" VerticalAlignment="Center"/>
                            <TextBlock Text="Console" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                </Grid>
            </Border>
        </Grid>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

$window.Add_SourceInitialized({
    try {
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $window).Handle
        $dark = 1
        [void][WinGetDwmHelper]::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
        [void][WinGetDwmHelper]::DwmSetWindowAttribute($hwnd, 19, [ref]$dark, 4)
    } catch {}
})

# Bind Controls
$txtWgVer             = $window.FindName("txtWgVer")
$txtRole              = $window.FindName("txtRole")
$btnElevate           = $window.FindName("btnElevate")
$statusDot            = $window.FindName("statusDot")
$txtStatusBadge       = $window.FindName("txtStatusBadge")
$pbMain               = $window.FindName("pbMain")
$tabMain              = $window.FindName("tabMain")
$logRow               = $window.FindName("logRow")
$btnToggleLog         = $window.FindName("btnToggleLog")

$navCurated           = $window.FindName("navCurated")
$navSearch            = $window.FindName("navSearch")
$navUpdates           = $window.FindName("navUpdates")
$navInstalled         = $window.FindName("navInstalled")
$navBackup            = $window.FindName("navBackup")

$txtCuratedSearch     = $window.FindName("txtCuratedSearch")
$cmbCuratedCategory   = $window.FindName("cmbCuratedCategory")
$chkHideInstalled     = $window.FindName("chkHideInstalled")
$btnRefreshCurated    = $window.FindName("btnRefreshCurated")
$dgCurated            = $window.FindName("dgCurated")
$btnCuratedSelectAll  = $window.FindName("btnCuratedSelectAll")
$btnCuratedClear      = $window.FindName("btnCuratedClear")
$txtCuratedCount      = $window.FindName("txtCuratedCount")
$chkCuratedSilent     = $window.FindName("chkCuratedSilent")
$btnCuratedInstall    = $window.FindName("btnCuratedInstall")

$txtSearchQuery       = $window.FindName("txtSearchQuery")
$btnSearchRun         = $window.FindName("btnSearchRun")
$dgSearch             = $window.FindName("dgSearch")
$btnSearchSelectAll   = $window.FindName("btnSearchSelectAll")
$btnSearchClear       = $window.FindName("btnSearchClear")
$btnSearchInstall     = $window.FindName("btnSearchInstall")

$btnCheckUpdates      = $window.FindName("btnCheckUpdates")
$dgUpdates            = $window.FindName("dgUpdates")
$btnUpdatesSelectAll  = $window.FindName("btnUpdatesSelectAll")
$btnUpdatesClear      = $window.FindName("btnUpdatesClear")
$btnUpgradeSelected   = $window.FindName("btnUpgradeSelected")
$btnUpgradeAll        = $window.FindName("btnUpgradeAll")

$btnLoadInstalled     = $window.FindName("btnLoadInstalled")
$txtInstalledFilter   = $window.FindName("txtInstalledFilter")
$dgInstalled          = $window.FindName("dgInstalled")
$btnInstalledSelectAll= $window.FindName("btnInstalledSelectAll")
$btnInstalledClear    = $window.FindName("btnInstalledClear")
$chkUninstallSilent   = $window.FindName("chkUninstallSilent")
$btnUninstallSelected = $window.FindName("btnUninstallSelected")

$txtBackupPath        = $window.FindName("txtBackupPath")
$btnBrowseBackup      = $window.FindName("btnBrowseBackup")
$btnExportJson        = $window.FindName("btnExportJson")
$btnImportJson        = $window.FindName("btnImportJson")

$txtLog               = $window.FindName("txtLog")
$btnClearLog          = $window.FindName("btnClearLog")

# Collections
$script:CuratedCollection   = New-Object 'System.Collections.ObjectModel.ObservableCollection[psobject]'
$script:SearchCollection    = New-Object 'System.Collections.ObjectModel.ObservableCollection[psobject]'
$script:UpdatesCollection   = New-Object 'System.Collections.ObjectModel.ObservableCollection[psobject]'
$script:InstalledCollection = New-Object 'System.Collections.ObjectModel.ObservableCollection[psobject]'

$dgCurated.ItemsSource   = $script:CuratedCollection
$dgSearch.ItemsSource    = $script:SearchCollection
$dgUpdates.ItemsSource   = $script:UpdatesCollection
$dgInstalled.ItemsSource = $script:InstalledCollection

# Sidebar Navigation
$navCurated.Add_Checked({ $tabMain.SelectedIndex = 0 })
$navSearch.Add_Checked({ $tabMain.SelectedIndex = 1 })
$navUpdates.Add_Checked({ $tabMain.SelectedIndex = 2 })
$navInstalled.Add_Checked({ $tabMain.SelectedIndex = 3 })
$navBackup.Add_Checked({ $tabMain.SelectedIndex = 4 })

# Console Drawer Toggle
$script:LogOpen = $false
function Set-LogDrawer {
    param([bool]$Open)
    $script:LogOpen = $Open
    $logRow.Height = if ($Open) { [System.Windows.GridLength]::new(155) } else { [System.Windows.GridLength]::new(0) }
}
$btnToggleLog.Add_Click({ Set-LogDrawer -Open (-not $script:LogOpen) })

# State & Background Engine
$script:LogQueue   = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:ActiveJob  = $null
$script:IsBusy     = $false
$script:PollTimer  = New-Object System.Windows.Threading.DispatcherTimer
$script:PollTimer.Interval = [TimeSpan]::FromMilliseconds(100)

$actionControls = @(
    $btnRefreshCurated, $btnCuratedInstall,
    $btnSearchRun, $btnSearchInstall,
    $btnCheckUpdates, $btnUpgradeSelected, $btnUpgradeAll,
    $btnLoadInstalled, $btnUninstallSelected,
    $btnExportJson, $btnImportJson
)

function Write-UiLog {
    param([string]$Message)
    $stamp = (Get-Date).ToString("HH:mm:ss")
    $txtLog.AppendText("[$stamp] $Message`r`n")
    $txtLog.ScrollToEnd()
}

function Set-UiBusy {
    param(
        [bool]$Busy,
        [string]$StatusText = "Ready"
    )
    $script:IsBusy = $Busy
    foreach ($ctrl in $actionControls) {
        $ctrl.IsEnabled = -not $Busy
    }
    if ($Busy) {
        $txtStatusBadge.Text = $StatusText
        $statusDot.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FBBF24")
        $pbMain.Visibility = [System.Windows.Visibility]::Visible
        $pbMain.IsIndeterminate = $true
    } else {
        $txtStatusBadge.Text = $StatusText
        $statusDot.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#4ADE80")
        $pbMain.IsIndeterminate = $false
        $pbMain.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Start-BackgroundTask {
    param(
        [Parameter(Mandatory)][string]$StatusText,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @(),
        [scriptblock]$OnCompleted,
        [switch]$ShowConsole
    )

    if ($script:IsBusy) { return }
    if ($ShowConsole) { Set-LogDrawer -Open $true }
    Set-UiBusy -Busy $true -StatusText $StatusText

    $ps = [PowerShell]::Create()
    $fnTable   = ${function:Invoke-WingetTable}.ToString()
    $fnResolve = ${function:Resolve-WingetPackageId}.ToString()

    $wrapper = {
        param($fnTableCode, $fnResolveCode, $logQueue, $userBlock, $userArgs)
        Set-Item -Path Function:\Invoke-WingetTable -Value $fnTableCode
        Set-Item -Path Function:\Resolve-WingetPackageId -Value $fnResolveCode
        $sb = [scriptblock]::Create($userBlock)
        & $sb $logQueue @userArgs
    }

    [void]$ps.AddScript($wrapper)
    [void]$ps.AddArgument($fnTable)
    [void]$ps.AddArgument($fnResolve)
    [void]$ps.AddArgument($script:LogQueue)
    [void]$ps.AddArgument($ScriptBlock.ToString())
    [void]$ps.AddArgument($ArgumentList)

    $asyncResult = $ps.BeginInvoke()
    $script:ActiveJob = [PSCustomObject]@{
        PowerShell  = $ps
        AsyncResult = $asyncResult
        OnCompleted = $OnCompleted
    }
    $script:PollTimer.Start()
}

$script:PollTimer.Add_Tick({
    $msg = $null
    while ($script:LogQueue.TryDequeue([ref]$msg)) {
        Write-UiLog $msg
    }

    if ($script:ActiveJob -and $script:ActiveJob.AsyncResult.IsCompleted) {
        $script:PollTimer.Stop()
        $job = $script:ActiveJob
        $script:ActiveJob = $null

        $output = $null
        try {
            $output = $job.PowerShell.EndInvoke($job.AsyncResult)
            if ($job.PowerShell.Streams.Error.Count -gt 0) {
                foreach ($err in $job.PowerShell.Streams.Error) {
                    Write-UiLog "[ERROR] $($err.ToString())"
                }
            }
        } catch {
            Write-UiLog "[ERROR] $($_.Exception.Message)"
        } finally {
            $job.PowerShell.Dispose()
            Set-UiBusy -Busy $false -StatusText "Ready"
        }

        if ($job.OnCompleted) {
            & $job.OnCompleted $output
        }
    }
})

# Filtering & Selection Helpers
function Update-CuratedCount {
    $count = ($script:CuratedCollection | Where-Object { $_.IsSelected }).Count
    $txtCuratedCount.Text = "$count selected"
}

function Apply-CuratedFilter {
    $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:CuratedCollection)
    if (-not $view) { return }

    $search = $txtCuratedSearch.Text.Trim()
    $cat = "$($cmbCuratedCategory.SelectedItem)"
    $hideInst = $chkHideInstalled.IsChecked -eq $true

    $view.Filter = {
        param($item)
        if ($hideInst -and $item.Status -eq "Installed") { return $false }
        if (-not [string]::IsNullOrWhiteSpace($cat) -and $cat -ne "All" -and $item.Category -ne $cat) { return $false }
        if (-not [string]::IsNullOrWhiteSpace($search)) {
            if ($item.Name -notlike "*$search*" -and $item.Id -notlike "*$search*") { return $false }
        }
        return $true
    }
    $view.Refresh()
}

function Apply-InstalledFilter {
    $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:InstalledCollection)
    if (-not $view) { return }

    $search = $txtInstalledFilter.Text.Trim()
    $view.Filter = {
        param($item)
        if ([string]::IsNullOrWhiteSpace($search)) { return $true }
        return ($item.Name -like "*$search*" -or $item.Id -like "*$search*")
    }
    $view.Refresh()
}

function Refresh-CuratedList {
    Write-UiLog "Scanning installed apps for Curated Pack..."
    Start-BackgroundTask -StatusText "Scanning installed apps..." -ScriptBlock {
        param($log)
        Invoke-WingetTable -Arguments @("list", "--accept-source-agreements")
    } -OnCompleted {
        param($res)
        $installedList = if ($res) { @($res) } else { @() }
        $ellipsis = [char]0x2026
        $exactIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $prefixes = New-Object System.Collections.Generic.List[string]

        foreach ($inst in $installedList) {
            $id = "$($inst.Id)".Trim()
            if ($id.EndsWith($ellipsis)) {
                $p = $id.TrimEnd($ellipsis)
                if ($p.Length -ge 8) { $prefixes.Add($p) }
            } elseif (-not [string]::IsNullOrWhiteSpace($id)) {
                [void]$exactIds.Add($id)
            }
        }

        $script:CuratedCollection.Clear()
        foreach ($app in $CuratedApps) {
            $isInst = $exactIds.Contains($app.Id)
            if (-not $isInst) {
                foreach ($p in $prefixes) {
                    if ($app.Id.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $isInst = $true
                        break
                    }
                }
            }
            $script:CuratedCollection.Add([PSCustomObject]@{
                IsSelected = $false
                Category   = $app.Category
                Name       = $app.Name
                Id         = $app.Id
                Source     = $app.Source
                Status     = if ($isInst) { "Installed" } else { "Available" }
            })
        }
        Apply-CuratedFilter
        Update-CuratedCount
        Write-UiLog "Curated status refreshed ($($installedList.Count) packages scanned)."
    }
}

function Invoke-BatchActionGui {
    param(
        [ValidateSet("install", "upgrade", "uninstall")][string]$Action,
        [array]$Packages,
        [bool]$Silent = $false,
        [scriptblock]$AfterDone
    )

    if (-not $Packages -or $Packages.Count -eq 0) {
        [System.Windows.MessageBox]::Show("Please select at least one application.", "WinGet App Manager", "OK", "Information") | Out-Null
        return
    }

    if ($Action -eq "uninstall") {
        $preview = ($Packages | ForEach-Object { " - $($_.Name) [$($_.Id)]" }) -join "`n"
        $ans = [System.Windows.MessageBox]::Show(
            "You are about to UNINSTALL $($Packages.Count) app(s):`n`n$preview`n`nProceed?",
            "Confirm Uninstall",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning
        )
        if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
    }

    $pkgList = @($Packages | ForEach-Object {
        [PSCustomObject]@{
            Name   = $_.Name
            Id     = $_.Id
            Source = if ($_.PSObject.Properties["Source"]) { $_.Source } else { "" }
        }
    })

    Start-BackgroundTask -ShowConsole -StatusText "Running $Action ($($pkgList.Count))..." -ArgumentList @($Action, $pkgList, $Silent) -ScriptBlock {
        param($log, $act, $pkgs, $isSilent)
        $total = $pkgs.Count
        $idx = 0
        $ok = 0; $skip = 0; $reb = 0; $fail = 0
        $failedNames = New-Object System.Collections.Generic.List[string]

        foreach ($p in $pkgs) {
            $idx++
            $disp = if ($p.Name) { $p.Name } else { $p.Id }
            $resolvedId = Resolve-WingetPackageId -Package $p

            if (-not $resolvedId) {
                $log.Enqueue("[$idx/$total] SKIPPED $act : $disp ($($p.Id)) -> Truncated ID could not be resolved.")
                $fail++
                $failedNames.Add("$disp ($($p.Id))")
                continue
            }

            $log.Enqueue("[$idx/$total] Running $act : $disp ($resolvedId)...")
            $hasSrc = -not [string]::IsNullOrWhiteSpace($p.Source)

            switch ($act) {
                "install" {
                    $args = @("install", "--id", $resolvedId, "-e", "--accept-package-agreements", "--accept-source-agreements")
                    if ($hasSrc) { $args += @("--source", $p.Source) }
                    if ($isSilent) { $args += "--silent" }
                    & winget @args 2>&1 | Out-Null
                }
                "upgrade" {
                    $args = @("upgrade", "--id", $resolvedId, "-e", "--accept-package-agreements", "--accept-source-agreements")
                    if ($hasSrc) { $args += @("--source", $p.Source) }
                    if ($isSilent) { $args += "--silent" }
                    & winget @args 2>&1 | Out-Null
                }
                "uninstall" {
                    $args = @("uninstall", "--id", $resolvedId, "-e")
                    if ($isSilent) { $args += "--silent" }
                    & winget @args 2>&1 | Out-Null
                }
            }

            switch ($LASTEXITCODE) {
                0           { $log.Enqueue("  -> Completed successfully."); $ok++ }
                3010        { $log.Enqueue("  -> Completed (reboot required)."); $reb++ }
                -1978335189 { $log.Enqueue("  -> Already up to date / no applicable update."); $skip++ }
                -1978335135 { $log.Enqueue("  -> Package already installed."); $skip++ }
                -1978335212 { $log.Enqueue("  -> No matching package found."); $fail++; $failedNames.Add($disp) }
                -1978335215 { $log.Enqueue("  -> Cancelled by user."); $fail++; $failedNames.Add($disp) }
                1602        { $log.Enqueue("  -> Cancelled by user."); $fail++; $failedNames.Add($disp) }
                default     { $log.Enqueue("  -> Finished with exit code: $LASTEXITCODE"); $fail++; $failedNames.Add("$disp [Code $LASTEXITCODE]") }
            }
        }

        $log.Enqueue("--- SUMMARY ($($act.ToUpper())): Success=$ok | Skipped=$skip | Reboot=$reb | Failed=$fail ---")
        if ($failedNames.Count -gt 0) {
            $log.Enqueue("Failed items: " + ($failedNames -join ", "))
        }
    } -OnCompleted {
        param($res)
        if ($AfterDone) { & $AfterDone }
    }
}

# Initialize Metadata & Defaults
$wgVer = (& winget --version) -join ""
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$roleShort = if ($isAdmin) { "Admin" } else { "User" }
$psVerShort = $PSVersionTable.PSVersion.ToString()
$txtWgVer.Text = "WinGet $wgVer"
$txtRole.Text  = "PS $psVerShort · $roleShort"
if (-not $isAdmin) {
    $btnElevate.Visibility = [System.Windows.Visibility]::Visible
}

$cmbCuratedCategory.Items.Add("All") | Out-Null
$CuratedApps.Category | Select-Object -Unique | ForEach-Object { $cmbCuratedCategory.Items.Add($_) | Out-Null }
$cmbCuratedCategory.SelectedIndex = 0

$txtBackupPath.Text = Join-Path ([Environment]::GetFolderPath("Desktop")) "winget-backup.json"

# Event Wiring
$btnElevate.Add_Click({
    if ($PSCommandPath) {
        $currentExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        Start-Process -FilePath $currentExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" -SkipRuntimeSelect" -Verb RunAs
        $window.Close()
    } else {
        [System.Windows.MessageBox]::Show("Save this script as a .ps1 file first to use Restart as Admin.", "WinGet App Manager", "OK", "Information") | Out-Null
    }
})

$txtCuratedSearch.Add_TextChanged({ Apply-CuratedFilter })
$cmbCuratedCategory.Add_SelectionChanged({ Apply-CuratedFilter })
$chkHideInstalled.Add_Checked({ Apply-CuratedFilter })
$chkHideInstalled.Add_Unchecked({ Apply-CuratedFilter })
$btnRefreshCurated.Add_Click({ Refresh-CuratedList })

$dgCurated.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [System.Windows.RoutedEventHandler]{ Update-CuratedCount })
$dgCurated.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, [System.Windows.RoutedEventHandler]{ Update-CuratedCount })

$btnCuratedSelectAll.Add_Click({
    $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:CuratedCollection)
    foreach ($item in $view) { $item.IsSelected = $true }
    $dgCurated.Items.Refresh()
    Update-CuratedCount
})
$btnCuratedClear.Add_Click({
    foreach ($item in $script:CuratedCollection) { $item.IsSelected = $false }
    $dgCurated.Items.Refresh()
    Update-CuratedCount
})
$btnCuratedInstall.Add_Click({
    $selected = @($script:CuratedCollection | Where-Object { $_.IsSelected })
    $silent = $chkCuratedSilent.IsChecked -eq $true
    Invoke-BatchActionGui -Action "install" -Packages $selected -Silent $silent -AfterDone { Refresh-CuratedList }
})

$runSearch = {
    $q = $txtSearchQuery.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($q)) { return }
    Write-UiLog "Searching WinGet for '$q'..."
    Start-BackgroundTask -StatusText "Searching '$q'..." -ArgumentList @($q) -ScriptBlock {
        param($log, $query)
        Invoke-WingetTable -Arguments @("search", $query, "--accept-source-agreements")
    } -OnCompleted {
        param($res)
        $script:SearchCollection.Clear()
        if ($res) {
            foreach ($r in $res) { $script:SearchCollection.Add($r) }
        }
        Write-UiLog "Search complete: $($script:SearchCollection.Count) result(s)."
    }
}
$btnSearchRun.Add_Click($runSearch)
$txtSearchQuery.Add_KeyDown({ if ($_.Key -eq 'Return') { & $runSearch } })
$btnSearchSelectAll.Add_Click({
    foreach ($i in $script:SearchCollection) { $i.IsSelected = $true }
    $dgSearch.Items.Refresh()
})
$btnSearchClear.Add_Click({
    foreach ($i in $script:SearchCollection) { $i.IsSelected = $false }
    $dgSearch.Items.Refresh()
})
$btnSearchInstall.Add_Click({
    $selected = @($script:SearchCollection | Where-Object { $_.IsSelected })
    Invoke-BatchActionGui -Action "install" -Packages $selected
})

$loadUpdates = {
    Write-UiLog "Checking for available updates..."
    Start-BackgroundTask -StatusText "Checking updates..." -ScriptBlock {
        param($log)
        Invoke-WingetTable -Arguments @("list", "--upgrade-available", "--accept-source-agreements")
    } -OnCompleted {
        param($res)
        $script:UpdatesCollection.Clear()
        if ($res) {
            foreach ($u in $res) { $script:UpdatesCollection.Add($u) }
        }
        Write-UiLog "Found $($script:UpdatesCollection.Count) available update(s)."
    }
}
$btnCheckUpdates.Add_Click($loadUpdates)
$btnUpdatesSelectAll.Add_Click({
    foreach ($i in $script:UpdatesCollection) { $i.IsSelected = $true }
    $dgUpdates.Items.Refresh()
})
$btnUpdatesClear.Add_Click({
    foreach ($i in $script:UpdatesCollection) { $i.IsSelected = $false }
    $dgUpdates.Items.Refresh()
})
$btnUpgradeSelected.Add_Click({
    $selected = @($script:UpdatesCollection | Where-Object { $_.IsSelected })
    Invoke-BatchActionGui -Action "upgrade" -Packages $selected -AfterDone $loadUpdates
})
$btnUpgradeAll.Add_Click({
    $ans = [System.Windows.MessageBox]::Show(
        "Upgrade ALL WinGet-managed applications now?`nMake sure running apps are closed.",
        "Confirm Upgrade All",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Write-UiLog "Running: winget upgrade --all ..."
    Start-BackgroundTask -ShowConsole -StatusText "Upgrading ALL..." -ScriptBlock {
        param($log)
        & winget upgrade --all --accept-package-agreements --accept-source-agreements 2>&1 | Out-Null
        $log.Enqueue("Upgrade ALL finished with exit code: $LASTEXITCODE")
    } -OnCompleted $loadUpdates
})

$loadInstalled = {
    Write-UiLog "Loading installed applications..."
    Start-BackgroundTask -StatusText "Loading installed apps..." -ScriptBlock {
        param($log)
        Invoke-WingetTable -Arguments @("list", "--accept-source-agreements")
    } -OnCompleted {
        param($res)
        $script:InstalledCollection.Clear()
        if ($res) {
            foreach ($item in $res) { $script:InstalledCollection.Add($item) }
        }
        Apply-InstalledFilter
        Write-UiLog "Loaded $($script:InstalledCollection.Count) installed application(s)."
    }
}
$btnLoadInstalled.Add_Click($loadInstalled)
$txtInstalledFilter.Add_TextChanged({ Apply-InstalledFilter })
$btnInstalledSelectAll.Add_Click({
    $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:InstalledCollection)
    foreach ($i in $view) { $i.IsSelected = $true }
    $dgInstalled.Items.Refresh()
})
$btnInstalledClear.Add_Click({
    foreach ($i in $script:InstalledCollection) { $i.IsSelected = $false }
    $dgInstalled.Items.Refresh()
})
$btnUninstallSelected.Add_Click({
    $selected = @($script:InstalledCollection | Where-Object { $_.IsSelected })
    $silent = $chkUninstallSilent.IsChecked -eq $true
    Invoke-BatchActionGui -Action "uninstall" -Packages $selected -Silent $silent -AfterDone $loadInstalled
})

$btnBrowseBackup.Add_Click({
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = "JSON files (*.json)|*.json|All files (*.*)|*.*"
    $dlg.FileName = "winget-backup.json"
    if ($dlg.ShowDialog() -eq $true) {
        $txtBackupPath.Text = $dlg.FileName
    }
})
$btnExportJson.Add_Click({
    $path = $txtBackupPath.Text.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($path)) { return }
    Write-UiLog "Exporting installed packages to '$path'..."
    Start-BackgroundTask -ShowConsole -StatusText "Exporting JSON..." -ArgumentList @($path) -ScriptBlock {
        param($log, $outPath)
        & winget export -o $outPath --accept-source-agreements 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $log.Enqueue("Backup saved successfully to: $outPath")
        } else {
            $log.Enqueue("Export finished with exit code: $LASTEXITCODE")
        }
    }
})
$btnImportJson.Add_Click({
    $path = $txtBackupPath.Text.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path $path)) {
        [System.Windows.MessageBox]::Show("Backup file not found:`n$path", "WinGet App Manager", "OK", "Error") | Out-Null
        return
    }
    Write-UiLog "Importing and installing packages from '$path'..."
    Start-BackgroundTask -ShowConsole -StatusText "Restoring JSON..." -ArgumentList @($path) -ScriptBlock {
        param($log, $inPath)
        & winget import -i $inPath --accept-package-agreements --accept-source-agreements 2>&1 | Out-Null
        $log.Enqueue("Import/Restore finished with exit code: $LASTEXITCODE")
    }
})

$btnClearLog.Add_Click({ $txtLog.Clear() })

$window.Add_ContentRendered({
    Write-UiLog "Active runtime: PowerShell $($PSVersionTable.PSVersion) ($roleShort)"
    Refresh-CuratedList
})

$window.Add_Closing({
    $script:PollTimer.Stop()
    if ($script:ActiveJob -and $script:ActiveJob.PowerShell) {
        try { $script:ActiveJob.PowerShell.Stop() } catch {}
        try { $script:ActiveJob.PowerShell.Dispose() } catch {}
    }
})

$window.ShowDialog() | Out-Null
