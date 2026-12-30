<#
.SYNOPSIS
Install the bridge on a Steam Frame over SSH, from Windows.

.EXAMPLE
.\install-from-windows.bat
Installs, finds the VoiceMeeter PC, and sets up VoiceMeeter if it is on this PC.

.EXAMPLE
.\install-from-windows.bat -HostName steamos@192.168.1.50:22 -PcIp 192.168.1.10
#>
[CmdletBinding()]
param(
    [string] $HostName,  # user@host:port; default: ssh_address in config\config.json
    [ValidatePattern('^(auto|\d{1,3}(\.\d{1,3}){3})$')] [string] $PcIp,
    [ValidateRange(1, 65535)] [int] $Port,
    [ValidatePattern('^[A-Za-z0-9_-]{1,16}$')] [string] $Stream,
    [ValidatePattern('^[A-Za-z0-9._-]+$')] [string] $Speaker,
    [switch] $Uninstall,
    [switch] $SkipVoiceMeeter
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot

if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
    throw "ssh not found. Add the Windows 'OpenSSH Client' optional feature."
}
# Windows' own tar; another one earlier in PATH may not accept Windows paths.
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
if (-not (Test-Path $tar)) { throw 'tar.exe not found. Windows 10 version 1803 or later is needed.' }

# Where the Frame is: -HostName, else ssh_address in config\config.json, else the default.
if (-not $HostName) {
    $configFile = Join-Path $root 'config\config.json'
    if (Test-Path $configFile) {
        try { $HostName = "$(([IO.File]::ReadAllText($configFile) | ConvertFrom-Json).steam_frame.ssh_address)" }
        catch { throw "config\config.json is not valid JSON: $($_.Exception.Message)" }
    }
    if (-not $HostName) { $HostName = 'steamos@frame:22' }
}
if ($HostName -notmatch '^((?:[A-Za-z0-9._-]+@)?[A-Za-z0-9._-]+)(?::(\d{1,5}))?$') {
    throw "SSH address '$HostName' must look like user@host:port, for example steamos@frame:22."
}
$target = $Matches[1]
$sshPort = if ($Matches[2]) { [int] $Matches[2] } else { 22 }
$address = "${target}:$sshPort"

# Say what is about to happen, and wait, before changing anything.
Write-Host ''
Write-Host '============================================================'
Write-Host '  Frame2PC'
Write-Host '  Hear your Steam Frame through your Windows PC headphones.'
Write-Host '============================================================'
if ($Uninstall) {
    Write-Host @"

This will sign in to your Frame at $address and remove the bridge.
Your VoiceMeeter settings are left as they are.
"@
} else {
    $voiceStep = if ($SkipVoiceMeeter) { 'Leave VoiceMeeter on this PC alone.' }
                 else { 'Set up VoiceMeeter on this PC: turn on VBAN, ask which device your headphones are, and add the incoming stream.' }
    Write-Host @"

This installer will:
  1. $voiceStep
  2. Sign in to your Frame over SSH at $address.
  3. Install a small service on the Frame. No sudo is needed.
While connected, the service turns off microphone echo cancellation.

Before you continue:
  - VoiceMeeter is installed and running.
  - The Frame is on and connected to this PC, with Developer Mode on
    and a password set.
  - If the address above is wrong, change "ssh_address" in config\config.json.
"@
}
if (-not [Console]::IsInputRedirected) {
    Read-Host "`nPress Enter to continue, or Ctrl+C to cancel" | Out-Null
}

# Copy only what the Frame needs, into a folder with a name nothing else uses.
$stage = 'frame2pc-install-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$local = Join-Path ([IO.Path]::GetTempPath()) $stage
$archive = "$local.tar.gz"
$files = 'scripts\install-from-frame.sh', 'scripts\uninstall-from-frame.sh', 'src\frame2pc.py',
         'systemd\frame2pc.service', 'config\config.json'
try {
    # VBAN has to be on before the Frame looks for VoiceMeeter. A PC without a
    # running VoiceMeeter is fine: it may be on another computer.
    $voicemeeter = Join-Path $PSScriptRoot 'configure-voicemeeter.ps1'
    $setUp = -not ($Uninstall -or $SkipVoiceMeeter)
    if ($setUp) {
        try { & $voicemeeter -EnableOnly }
        catch {
            Write-Warning "$($_.Exception.Message) VoiceMeeter on this PC was not set up."
            $setUp = $false
        }
    }

    # Ask for the headphones now, before any password prompt, and remember them.
    if ($setUp) {
        try {
            $configPath = Join-Path $root 'config\config.json'
            $template = if (Test-Path $configPath) { $configPath } else { Join-Path $root 'config\config.example.json' }
            $config = [IO.File]::ReadAllText($template) | ConvertFrom-Json
            $headphones = & $voicemeeter -ChooseOutput -Default "$($config.voicemeeter.hardware_out)"
            if ($headphones -and $headphones -ne $config.voicemeeter.hardware_out) {
                if (-not $config.voicemeeter) {
                    $config | Add-Member -NotePropertyName voicemeeter -NotePropertyValue (New-Object psobject) -Force
                }
                $config.voicemeeter | Add-Member -NotePropertyName hardware_out -NotePropertyValue "$headphones" -Force
                [IO.File]::WriteAllText($configPath, (($config | ConvertTo-Json) + "`n"))
                Write-Host 'Saved your choice in config\config.json.'
            }
        } catch {
            Write-Warning "$($_.Exception.Message) Choose Hardware Out A1 in VoiceMeeter yourself."
        }
    }

    foreach ($file in $files) {
        $source = Join-Path $root $file
        if (-not (Test-Path $source)) {
            if ($file -eq 'config\config.json') { continue }
            throw "Missing file: $source"
        }
        $copy = Join-Path $local $file
        New-Item -ItemType Directory -Force (Split-Path $copy) | Out-Null
        # The Frame needs Unix line endings, whatever Git did on this PC.
        $text = [IO.File]::ReadAllText($source).Replace("`r`n", "`n")
        [IO.File]::WriteAllText($copy, $text)
    }

    if ($Uninstall) {
        $command = "bash $stage/scripts/uninstall-from-frame.sh"
    } else {
        $command = "bash $stage/scripts/install-from-frame.sh"
        if ($PcIp) { $command += " $PcIp" }
        if ($Port) { $command += " --port $Port" }
        if ($Stream) { $command += " --stream $Stream" }
        if ($Speaker) { $command += " --speaker $Speaker" }
    }
    # Copy and run over a single connection, so a password is asked only once.
    # The files travel inside the command itself: with a password prompt, Windows'
    # ssh may never pass on the end of piped input, and the Frame waits forever.
    & $tar -czf $archive -C $local .
    if ($LASTEXITCODE -ne 0) { throw 'Could not pack the files.' }
    $data = [Convert]::ToBase64String([IO.File]::ReadAllBytes($archive))
    $remote = "echo 'Signed in to the Frame. Unpacking files...'; mkdir $stage && echo $data | base64 -d | tar -xzmf - -C $stage && $command; status=`$?; rm -rf $stage; exit `$status"
    # Windows limits a command line to 32767 characters.
    if ($remote.Length -gt 30000) { throw 'The files are too large to send this way.' }
    Write-Host "Connecting to $address. If asked for the password, type it and press Enter."
    & ssh -n -p $sshPort $target $remote | Tee-Object -Variable report | Out-Host
    # ssh uses 255 for its own failures: no connection, or sign-in refused.
    if ($LASTEXITCODE -eq 255) {
        Write-Host "`nCould not sign in to $address. Check that the Frame is on, the password is right, and ""ssh_address"" in config\config.json is correct." -ForegroundColor Red
        exit 1
    }
    if ($LASTEXITCODE -ne 0) { throw "The script on the Frame failed (exit $LASTEXITCODE)." }

    if ($setUp) {
        # The Frame reports the values VoiceMeeter needs.
        $values = @{}
        foreach ($line in $report) {
            if ($line -match '^\s*(Stream Name|IP Address From|Port)\s*:\s*(\S+)\s*$') {
                $values[$Matches[1]] = $Matches[2]
            }
        }
        try {
            & $voicemeeter -FrameIp $values['IP Address From'] -Stream $values['Stream Name'] -Port $values['Port']
        } catch {
            Write-Warning "$($_.Exception.Message) Set up the stream by hand: docs\voicemeeter.md"
        }
    }
} finally {
    Remove-Item -Recurse -Force $local, $archive -ErrorAction SilentlyContinue
}
