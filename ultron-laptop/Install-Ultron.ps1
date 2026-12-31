# Installs Ultron (github.com/codeWithNitish01/OpenUltron, Apache 2.0) on a Windows laptop.
# Safe to run again: it skips what is there and repairs what isn't. Works in Windows PowerShell 5.1.
param(
    [switch] $Remove,
    [string] $Root = (Join-Path $env:LOCALAPPDATA 'Ultron'),
    [string] $PythonVersion = '3.12'
)
$ErrorActionPreference = 'Stop'

# The exact version that was read and tested. A newer one is a deliberate change here, never automatic.
$Commit = '881ddba'
$CommitFull = '881ddba9c5fd29bb017a0e80c9a455c2aa47b849'
$Repo = 'https://github.com/codeWithNitish01/OpenUltron.git'
$Model = 'qwen3.5:2b'          # Ultron won't start without a local model; this one also reads the screen
$Ollama = 'http://127.0.0.1:11434'

$Src = Join-Path $Root 'src'
$Config = Join-Path $env:USERPROFILE '.openjarvis'   # Ultron's own name for its settings folder
$Keys = Join-Path $Config 'cloud-keys.env'
$VenvPython = Join-Path (Join-Path (Join-Path $Src '.venv') 'Scripts') 'python.exe'

function Step($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }
function Good($text) { Write-Host "   [OK] $text" -ForegroundColor Green }
function Note($text) { Write-Host "   $text" }

# Runs a program and stops with a plain message when it fails.
function Run([string] $what, [scriptblock] $do) {
    & $do
    if ($LASTEXITCODE -ne 0) { throw "$what failed (code $LASTEXITCODE). Check the internet connection, then run this installer again: it carries on where it stopped." }
}

# A program installed a moment ago isn't on this window's PATH yet.
function Update-Path {
    $new = @([Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User')) -join ';'
    $env:Path = [Environment]::ExpandEnvironmentVariables($new) + ';' + $env:Path
}

function Install-Tool([string] $name, [string] $command, [string] $id) {
    if (Get-Command $command -ErrorAction SilentlyContinue) { Good "$name is there"; return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "Windows' app installer (winget) is missing. Install 'App Installer' from the Microsoft Store, then run this again."
    }
    Note "Installing $name... Windows may ask for permission."
    & winget install --id $id --exact --source winget --silent --accept-source-agreements --accept-package-agreements | Out-Host
    Update-Path
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "$name didn't install, or Windows can't see it yet. Restart the laptop and run this installer again."
    }
    Good "$name installed"
}

function Get-NodeVersion {
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) { return [version] '0.0.0' }
    return [version] ((& node --version) -replace '^v', '' -replace '-.*$', '')
}

function Get-UltronProcess {
    Get-Process -Name python, pythonw -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Src, [StringComparison]::OrdinalIgnoreCase) }
}

function Get-OllamaModels {
    try { $answer = Invoke-RestMethod -UseBasicParsing -TimeoutSec 5 "$Ollama/api/tags" } catch { return $null }
    return , @($answer.models | Where-Object { $_ } | ForEach-Object { $_.name })
}

# Sets KEY=value lines in the settings file, keeping everything else in it.
function Set-Settings([System.Collections.IDictionary] $values) {
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Keys) { foreach ($l in [IO.File]::ReadAllLines($Keys)) { $lines.Add($l) } }
    foreach ($name in $values.Keys) {
        $at = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].TrimStart().StartsWith("$name=")) { $at = $i } }
        if ($at -ge 0) { $lines[$at] = "$name=$($values[$name])" } else { $lines.Add("$name=$($values[$name])") }
    }
    New-Item -ItemType Directory -Force -Path $Config | Out-Null
    [IO.File]::WriteAllText($Keys, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
}

function Get-Setting([string] $name) {
    if (-not (Test-Path -LiteralPath $Keys)) { return '' }
    foreach ($l in [IO.File]::ReadAllLines($Keys)) { if ($l.TrimStart().StartsWith("$name=")) { return $l.Substring($l.IndexOf('=') + 1).Trim() } }
    return ''
}

function Ask([string] $question, [string] $default) {
    $a = (Read-Host "   $question [$default]").Trim()
    if ($a) { return $a }
    return $default
}

function Set-Language {
    $pack = Join-Path (Join-Path (Join-Path (Join-Path $Src 'src') 'ultron') 'languages') 'nl.json'
    $now = '1'
    if ((Get-Setting 'ULTRON_STT_LANGUAGE') -eq 'nl') { $now = '2' }
    Note 'Which language will you speak to Ultron?'
    Note '  1) English (fastest)'
    Note '  2) Dutch (new, a bit slower, only with the orb; quick commands like "volume 40" stay English)'
    $dutch = (Ask 'Choose 1 or 2' $now) -eq '2'
    if ($dutch) {
        Note 'Before Ultron sends or deletes something, it asks you. In Dutch these words will count:'
        Note '  YES: ja, jazeker, zeker, doe maar, ga je gang, stuur maar, verstuur maar'
        Note '  NO:  nee, neen, niet, annuleer, laat maar, wacht, hou op'
        $dutch = (Read-Host '   Are these right? Type y to use them, or press Enter to stay in English') -match '^\s*(y|yes|j|ja)\s*$'
    }
    if ($dutch) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'nl.json') -Destination $pack -Force
        Set-Settings ([ordered]@{ ULTRON_STT_LANGUAGE = 'nl'; ULTRON_REPLY_LANGUAGE = 'Dutch'; ULTRON_VOICE = 'nl-NL-MaartenNeural'; ULTRON_DESKTOP_STT = 'small' })
        Good 'Ultron will listen and answer in Dutch'
    } else {
        if (Test-Path -LiteralPath $pack) { Remove-Item -LiteralPath $pack }
        if ($now -eq '2') { Set-Settings ([ordered]@{ ULTRON_STT_LANGUAGE = ''; ULTRON_REPLY_LANGUAGE = ''; ULTRON_VOICE = ''; ULTRON_DESKTOP_STT = '' }) }
        Good 'Ultron will listen and answer in English'
    }
}

function Remove-Ultron {
    if (Get-UltronProcess) { throw 'Ultron is running. Right-click its icon near the clock, choose Quit, then run this again.' }
    if (Test-Path -LiteralPath (Join-Path $Src 'Start Ultron.cmd')) {
        if ((Read-Host "   Delete Ultron from ${Src}? Type y") -notmatch '^\s*(y|yes)\s*$') { Note 'Nothing was removed.'; return }
        # cmd's rd copes with the very long paths inside node_modules; PowerShell 5.1 doesn't.
        & cmd /c rd /s /q "$Src"
        foreach ($folder in 'Desktop', 'Programs') {
            $place = [Environment]::GetFolderPath($folder)
            if (-not $place) { continue }
            $link = Join-Path $place 'Ultron.lnk'
            if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link }
        }
        if (Test-Path -LiteralPath $Src) { Note "Some files in $Src are still in use. Restart the laptop and run this again." } else { Good 'Ultron is removed' }
    } else { Note 'Ultron is not installed.' }
    if (Test-Path -LiteralPath $Config) {
        Note "Your keys, chats and voiceprint are still in $Config."
        if ((Read-Host '   Delete those too? This cannot be undone. Type DELETE, or press Enter to keep them') -ceq 'DELETE') {
            Remove-Item -LiteralPath $Config -Recurse -Force
            Good 'Your keys, chats and voiceprint are deleted'
        }
    }
}

function Install-Ultron {
    Step '1 of 7  Checking the laptop'
    $pc = Get-CimInstance Win32_ComputerSystem
    $ram = [math]::Round($pc.TotalPhysicalMemory / 1GB)
    $free = [math]::Round((Get-PSDrive -Name ([IO.Path]::GetPathRoot($Root).Substring(0, 1))).Free / 1GB)
    if ([Environment]::OSVersion.Version.Build -lt 17763) { throw 'Ultron needs Windows 10 (1809) or Windows 11.' }
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { throw "This laptop has an ARM processor. Ultron's packages are made for Intel and AMD." }
    if (-not (Test-Path -LiteralPath $VenvPython) -and $free -lt 15) { throw "Ultron needs about 15 GB of free space; this laptop has $free GB." }
    if (Get-UltronProcess) { throw 'Ultron is running. Right-click its icon near the clock, choose Quit, then run this again.' }
    Good "$ram GB memory, $free GB free"
    if ($ram -lt 8) { Note 'With less than 8 GB of memory, offline answers will be slow. Online answers are not affected.' }

    Step '2 of 7  The programs Ultron needs'
    Install-Tool 'Git' 'git' 'Git.Git'
    Install-Tool 'uv (gets Python)' 'uv' 'astral-sh.uv'
    if ((Get-NodeVersion) -lt [version] '22.22.0') {
        if (Get-Command node -ErrorAction SilentlyContinue) {
            Note "Node.js $(Get-NodeVersion) is too old; updating it."
            & winget install --id OpenJS.NodeJS.LTS --exact --source winget --silent --accept-source-agreements --accept-package-agreements | Out-Host
            Update-Path
        } else { Install-Tool 'Node.js' 'node' 'OpenJS.NodeJS.LTS' }
        if ((Get-NodeVersion) -lt [version] '22.22.0') { throw 'Node.js 22.22 or newer is needed. Install the LTS version from https://nodejs.org, then run this again.' }
    }
    Good "Node.js $(Get-NodeVersion)"
    if ($null -eq (Get-OllamaModels)) { Install-Tool 'Ollama (offline AI)' 'ollama' 'Ollama.Ollama' }

    Step '3 of 7  Downloading Ultron'
    if (-not (Test-Path -LiteralPath (Join-Path $Src '.git'))) {
        if ((Test-Path -LiteralPath $Src) -and (Get-ChildItem -LiteralPath $Src -Force)) { throw "$Src already holds other files. Move them away, then run this again." }
        Run 'Preparing the folder' { git init --quiet $Src }
    }
    Run 'Preparing the folder' { git -C $Src config core.longpaths true }
    Run 'Downloading Ultron' { git -C $Src fetch --quiet --depth 1 $Repo $CommitFull }
    Run 'Unpacking Ultron' { git -C $Src checkout --quiet --detach $CommitFull }
    Good "Ultron, tested version $Commit"

    Step '4 of 7  Installing its parts (the longest step)'
    Push-Location $Src
    try {
        Run 'Installing the Python parts' { uv sync --locked --python $PythonVersion --extra desktop --extra voice --extra ultron-desktop --extra browser }
        Set-Location (Join-Path $Src 'frontend')
        Run 'Installing the window' { npx.cmd -y npm@11.19.0 ci --no-fund --no-audit }
    } finally { Pop-Location }
    Good 'All parts are installed'

    Step '5 of 7  The offline AI (about 2 GB, once)'
    if ($null -eq (Get-OllamaModels)) {
        Start-Process -FilePath 'ollama' -ArgumentList 'serve' -WindowStyle Hidden
        for ($i = 0; $i -lt 30 -and $null -eq (Get-OllamaModels); $i++) { Start-Sleep -Seconds 1 }
    }
    $models = Get-OllamaModels
    if ($null -eq $models) { throw 'Ollama did not start. Open Ollama from the Start menu, then run this again.' }
    if ($models -notcontains $Model) { Run 'Downloading the offline AI' { ollama pull $Model } }
    Good "$Model is ready"

    Step '6 of 7  Your settings'
    if (-not (Test-Path -LiteralPath (Join-Path $Config 'config.toml'))) {
        Push-Location $Src
        try { Run 'Making the settings' { & $VenvPython -m ultron.cli init --engine ollama --no-download --no-analytics --no-scan --force | Out-Null } } finally { Pop-Location }
    }
    $first = -not (Get-Setting 'ULTRON_PROVIDER')
    if (-not (Get-Setting 'ULTRON_CREATOR')) {
        $name = (Read-Host '   Your first name (stays on this laptop; Enter to skip)').Trim()
        $city = (Read-Host '   Your city, for the weather (Enter to skip)').Trim()
        Set-Settings ([ordered]@{ ULTRON_CREATOR = $name; ULTRON_HOME_CITY = $city })
    }
    if (-not (Get-Setting 'OMNIROUTE_LOCAL_FALLBACK')) { Set-Settings ([ordered]@{ OMNIROUTE_LOCAL_FALLBACK = $Model; ULTRON_VISION_MODEL = $Model }) }
    Set-Language
    if ($first) {
        Write-Host ''
        Note "Now Ultron's own questions. For the best result:"
        Note '  - AI: choose 1 (NVIDIA, free). Pilot is tuned for it. Make a key at https://build.nvidia.com'
        Note '  - Ollama and models: press Enter each time.'
        Note '  - Extras: type y to connect Gmail and Google Calendar, or Enter to do that later.'
        Note '  Paste your key only in this window. It stays on this laptop.'
    }
    Push-Location $Src
    try {
        if ($first) { & $VenvPython -m ultron.launcher --setup --no-start } else { & $VenvPython -m ultron.launcher --no-start }
        if ($LASTEXITCODE -ne 0) { throw "Ultron's setup stopped. The lines above say why." }

        Step '7 of 7  Starting Ultron'
        & $VenvPython -m ultron.launcher --shortcut
        if ($LASTEXITCODE -ne 0) { Note "No shortcut was made. You can start Ultron with 'Start Ultron.cmd' in $Src." }
        & $VenvPython -m ultron.launcher
        if ($LASTEXITCODE -ne 0) { throw "Ultron is installed but didn't start. The lines above say why." }
    } finally { Pop-Location }
    Write-Host ''
    Good 'Done. From now on, start it with the Ultron icon on your desktop.'
    Note 'Try: "Ultron, what is the weather?" and then "Ultron, pilot mode. Open Calculator and add 12 and 30."'
    Note 'Stop Pilot at any time: press Esc twice, or move the mouse.'
}

try {
    if ($env:OS -ne 'Windows_NT') { throw 'This installer is for a Windows laptop.' }
    if ($Remove) { Remove-Ultron } else { Install-Ultron }
} catch {
    Write-Host ''
    Write-Host "   [X] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
