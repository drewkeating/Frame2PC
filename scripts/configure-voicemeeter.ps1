<#
.SYNOPSIS
Set up VoiceMeeter's incoming VBAN stream for the Steam Frame.

.DESCRIPTION
Uses VoiceMeeter's Remote API. It changes only the incoming stream with the
given name, or else one that is off and unused. Other streams are not touched.

.EXAMPLE
.\configure-voicemeeter.ps1 -FrameIp 192.168.1.20
.EXAMPLE
.\configure-voicemeeter.ps1 -ChooseOutput
Lists the audio devices, asks which one to use for A1 (your headphones), and
returns its name.
.EXAMPLE
.\configure-voicemeeter.ps1 -List
Shows the current settings without changing anything.
#>
[CmdletBinding()]
param(
    [ValidatePattern('^\d{1,3}(\.\d{1,3}){3}$')] [string] $FrameIp,
    [ValidatePattern('^[A-Za-z0-9_-]{1,16}$')] [string] $Stream = 'SteamFrame',
    [ValidateRange(1, 65535)] [int] $Port = 6980,
    [switch] $EnableOnly,
    [switch] $ChooseOutput,
    [string] $Default,
    [switch] $List
)
$ErrorActionPreference = 'Stop'
if (-not ($List -or $EnableOnly -or $ChooseOutput -or $FrameIp)) {
    throw 'Give -FrameIp, -EnableOnly, -ChooseOutput or -List.'
}

$key = 'Microsoft\Windows\CurrentVersion\Uninstall\VB:Voicemeeter {17359A74-1236-5467}'
$entry = "HKLM:\SOFTWARE\WOW6432Node\$key", "HKLM:\SOFTWARE\$key" |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $entry) { throw 'VoiceMeeter is not installed on this PC.' }
$folder = Split-Path (Get-ItemProperty $entry).UninstallString.Trim('"')
$dll = if ([IntPtr]::Size -eq 8) { 'VoicemeeterRemote64.dll' } else { 'VoicemeeterRemote.dll' }
$path = (Join-Path $folder $dll).Replace('\', '\\')

Add-Type -Namespace SteamFrame -Name Voicemeeter -MemberDefinition @"
[DllImport("$path")] public static extern int VBVMR_Login();
[DllImport("$path")] public static extern int VBVMR_Logout();
[DllImport("$path")] public static extern int VBVMR_IsParametersDirty();
[DllImport("$path")] public static extern int VBVMR_GetParameterFloat([MarshalAs(UnmanagedType.LPStr)] string name, out float value);
[DllImport("$path")] public static extern int VBVMR_SetParameterFloat([MarshalAs(UnmanagedType.LPStr)] string name, float value);
[DllImport("$path")] public static extern int VBVMR_GetParameterStringW([MarshalAs(UnmanagedType.LPStr)] string name, [MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder value);
[DllImport("$path")] public static extern int VBVMR_SetParameterStringW([MarshalAs(UnmanagedType.LPStr)] string name, [MarshalAs(UnmanagedType.LPWStr)] string value);
[DllImport("$path")] public static extern int VBVMR_Output_GetDeviceNumber();
[DllImport("$path")] public static extern int VBVMR_Output_GetDeviceDescW(int index, out int type, [MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder name, [MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder hardwareId);
"@
$vm = [SteamFrame.Voicemeeter]

# VoiceMeeter needs a moment to publish its settings, and to apply changes.
function Sync-Settings {
    Start-Sleep -Milliseconds 300
    for ($i = 0; $i -lt 50 -and $vm::VBVMR_IsParametersDirty() -eq 1; $i++) {
        Start-Sleep -Milliseconds 20
    }
}

function Get-Number([string] $name) {
    [float] $value = 0
    $code = $vm::VBVMR_GetParameterFloat($name, [ref] $value)
    if ($code -ne 0) { throw "VoiceMeeter could not read $name (error $code)." }
    [int] $value
}

function Get-Text([string] $name) {
    $value = New-Object System.Text.StringBuilder 512
    $code = $vm::VBVMR_GetParameterStringW($name, $value)
    if ($code -ne 0) { throw "VoiceMeeter could not read $name (error $code)." }
    $value.ToString()
}

# Writes only what differs, and remembers that something changed.
function Set-Setting([string] $name, $value) {
    if ($value -is [string]) {
        if ((Get-Text $name) -ceq $value) { return }
        $code = $vm::VBVMR_SetParameterStringW($name, $value)
    } else {
        if ((Get-Number $name) -eq $value) { return }
        $code = $vm::VBVMR_SetParameterFloat($name, $value)
    }
    if ($code -ne 0) { throw "VoiceMeeter rejected $name (error $code)." }
    $script:changed = $true
    Sync-Settings
}

# Output devices of one driver type (1 = MME, 3 = WDM), without VoiceMeeter's own.
function Get-OutputDevices([int] $wanted) {
    $count = $vm::VBVMR_Output_GetDeviceNumber()
    for ($i = 0; $i -lt $count; $i++) {
        [int] $type = 0
        $name = New-Object System.Text.StringBuilder 512
        $id = New-Object System.Text.StringBuilder 512
        if ($vm::VBVMR_Output_GetDeviceDescW($i, [ref] $type, $name, $id) -eq 0 -and
            $type -eq $wanted -and $name.ToString() -notmatch 'VoiceMeeter') {
            $name.ToString()
        }
    }
}

# Asks which device to use for A1, sets it, and returns its name.
function Select-Output([string] $saved) {
    $driver = 'wdm'
    $devices = @(Get-OutputDevices 3)
    if (-not $devices) { $driver = 'mme'; $devices = @(Get-OutputDevices 1) }
    if (-not $devices) { Write-Warning 'VoiceMeeter lists no audio output devices.'; return }

    $current = Get-Text 'Bus[0].device.name'
    # Offer the saved device if it is plugged in, else whatever A1 uses now.
    $offer = if ($devices -contains $saved) { $saved } elseif ($devices -contains $current) { $current }
    if ($saved -and $devices -notcontains $saved) { Write-Host "Your saved device '$saved' is not available." }

    Write-Host "`nWhich device are your headphones? VoiceMeeter will use it as output A1."
    for ($i = 0; $i -lt $devices.Count; $i++) {
        $mark = if ($devices[$i] -eq $current) { '  (in use now)' } else { '' }
        Write-Host ('  {0,2}. {1}{2}' -f ($i + 1), $devices[$i], $mark)
    }
    $hint = if ($offer) { "Enter = $offer" } else { 'Enter = leave unchanged' }
    $choice = $null
    while ($true) {
        $answer = "$(Read-Host "Number [$hint]")".Trim()
        if (-not $answer) { $choice = $offer; break }
        $number = 0
        if ([int]::TryParse($answer, [ref] $number) -and $number -ge 1 -and $number -le $devices.Count) {
            $choice = $devices[$number - 1]
            break
        }
        Write-Host "Type a number from 1 to $($devices.Count)."
    }
    if (-not $choice) { return }

    if ($choice -ne $current) {
        $code = $vm::VBVMR_SetParameterStringW("Bus[0].device.$driver", $choice)
        if ($code -ne 0) { throw "VoiceMeeter rejected the device (error $code)." }
        # The audio engine restarts to open the new device.
        for ($i = 0; $i -lt 20 -and (Get-Text 'Bus[0].device.name') -ne $choice; $i++) {
            Start-Sleep -Milliseconds 250
            Sync-Settings
        }
        if ((Get-Text 'Bus[0].device.name') -ne $choice) {
            Write-Warning "VoiceMeeter did not switch to '$choice'. Choose it under Hardware Out A1."
        }
    }
    Write-Host "VoiceMeeter output A1: $choice"
    $choice
}

$login = $vm::VBVMR_Login()
if ($login -lt 0) { throw "Could not connect to VoiceMeeter (error $login)." }
try {
    if ($login -eq 1) { throw 'VoiceMeeter is not running. Start it and try again.' }
    Sync-Settings
    $script:changed = $false

    if ($ChooseOutput) {
        Select-Output $Default
        return
    }

    if ($List) {
        "vban.Enable = $(Get-Number 'vban.Enable')"
        foreach ($i in 0..7) {
            $p = "vban.instream[$i]"
            try {
                '{0}: on={1} name={2} ip={3} port={4} route={5}' -f $i, (Get-Number "$p.on"),
                    (Get-Text "$p.name"), (Get-Text "$p.ip"), (Get-Number "$p.port"), (Get-Number "$p.route")
            } catch { break }  # fewer slots in this edition
        }
        return
    }

    Set-Setting 'vban.Enable' 1
    if ($EnableOnly) {
        if ($script:changed) { Write-Host 'VoiceMeeter: turned VBAN on.' }
        return
    }

    # Reuse our own stream; otherwise take one that is off with no address.
    $slot = $null
    $free = $null
    foreach ($i in 0..7) {
        $p = "vban.instream[$i]"
        try { $name = Get-Text "$p.name" } catch { break }
        if ($name -eq $Stream) { $slot = $i; break }
        # Audio slots are named Stream1, Stream2, ...; others carry MIDI or commands.
        if ($null -eq $free -and $name -match '^Stream\d+$' -and (Get-Number "$p.on") -eq 0 -and
            -not (Get-Text "$p.ip")) { $free = $i }
    }
    $isNew = $null -eq $slot
    if ($isNew) { $slot = $free }
    if ($null -eq $slot) { throw 'No unused incoming VBAN stream in VoiceMeeter. See docs\voicemeeter.md.' }

    $p = "vban.instream[$slot]"
    Set-Setting "$p.name" $Stream
    Set-Setting "$p.ip" $FrameIp
    Set-Setting "$p.port" $Port
    Set-Setting "$p.on" 1

    # On first setup, make the input audible on the headphones (bus A1).
    $strip = Get-Number "$p.route"
    if ($isNew) {
        Set-Setting "Strip[$strip].A1" 1
        if ((Get-Number "Strip[$strip].B1") -eq 1) {
            Write-Warning "VoiceMeeter input $($strip + 1) also goes to B, so apps using VoiceMeeter as a microphone will hear the Frame."
        }
    }

    if ((Get-Text "$p.ip") -ne $FrameIp -or (Get-Number "$p.on") -ne 1) {
        throw 'VoiceMeeter did not keep the settings. See docs\voicemeeter.md.'
    }
    $state = if ($script:changed) { 'set up' } else { 'was already set up' }
    Write-Host "VoiceMeeter: incoming stream '$Stream' from $FrameIp $state (input $($strip + 1))."
} finally {
    $vm::VBVMR_Logout() | Out-Null
}
