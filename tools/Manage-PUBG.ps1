[CmdletBinding()]
param(
    [ValidateSet('Enable','Disable','Restore','Status','Verify')][string]$Action = 'Status',
    [ValidatePattern('^\{?[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\}?$')][string]$DeviceId,
    [ValidateSet('Distance','QuietSteps')][string]$Preset = 'Distance',
    [switch]$Pause
)
$ErrorActionPreference = 'Stop'
$script:Marker = '# Managed by pubg-equalizer-apo'
$script:HeadphoneName = 'HyperX Cloud III'
$script:ApoKey = 'HKLM:\SOFTWARE\EqualizerAPO'
$script:RenderRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
$script:TraceLog = Join-Path $env:windir 'ServiceProfiles\LocalService\AppData\Local\Temp\EqualizerAPO.log'
$script:PresetFiles = [ordered]@{ Distance = 'PUBG-CloudIII.txt'; QuietSteps = 'PUBG-CloudIII-QuietSteps.txt' }

function Get-PresetTemplate([string]$ProjectRoot, [string]$Name) {
    return Join-Path $ProjectRoot ('presets\' + $script:PresetFiles[$Name])
}

# Name of the preset currently written to the APO config folder, from its first line.
function Get-ActivePresetName([string]$Directory) {
    $profileFile = Join-Path $Directory 'pubg-cloudiii.txt'
    if (-not (Test-Path -LiteralPath $profileFile)) { return '(none)' }
    $first = @(Get-Content -LiteralPath $profileFile -TotalCount 1)[0]
    if ($first -match '^# PUBG preset: (\w+)') { return $Matches[1] }
    return '(older preset without a name)'
}

function Write-Utf8File([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

function Format-DeviceId([string]$Id) {
    if (-not $Id) { return $null }
    return ([Guid]::Parse($Id)).ToString('B')
}

function Set-PubgConfiguration {
    param([string]$Directory, [ValidateSet('Enable','Disable','Restore')][string]$Mode,
          [string]$SelectedDevice, [string]$Template, [string]$Plugin)
    $configFile = Join-Path $Directory 'config.txt'
    $stateFile = Join-Path $Directory '.pubg-apo-state.json'
    $profileFile = Join-Path $Directory 'pubg-cloudiii.txt'
    $state = if (Test-Path -LiteralPath $stateFile) { Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } else { $null }
    if ($state -and $state.Active) {
        if (-not (Test-Path -LiteralPath $configFile) -or -not ([IO.File]::ReadAllText($configFile)).StartsWith($script:Marker)) {
            throw 'config.txt was changed outside this manager. No files overwritten. Restore your backup manually or inspect the change first.'
        }
    }
    if ($Mode -eq 'Enable') {
        $id = Format-DeviceId $SelectedDevice
        if (-not (Test-Path -LiteralPath $Plugin -PathType Leaf)) { throw 'ReaComp DLL is missing; no configuration changed.' }
        if (-not (Test-Path -LiteralPath $Template -PathType Leaf)) { throw 'Preset file is missing; no configuration changed.' }
        if (-not $state -or -not $state.Active) {
            $backupDir = Join-Path $Directory 'pubg-backups'
            $null = New-Item -ItemType Directory -Path $backupDir -Force
            $existed = Test-Path -LiteralPath $configFile -PathType Leaf
            $backup = Join-Path $backupDir ('config-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.txt')
            if ($existed) { Copy-Item -LiteralPath $configFile -Destination $backup }
            $state = [pscustomobject]@{Version=1;Active=$true;OriginalExisted=$existed;Backup=$backup;DeviceId=$id}
        }
        $state.DeviceId = $id
        $preset = [IO.File]::ReadAllText($Template).Replace('C:\Program Files\VSTPlugins\ReaPlugs\reacomp-standalone.dll', $Plugin)
        Write-Utf8File $profileFile $preset
        $root = "$script:Marker`r`n# Applies to one playback endpoint only.`r`nDevice: $id`r`nChannel: L R`r`nInclude: pubg-cloudiii.txt`r`n"
        Write-Utf8File $configFile $root
        Write-Utf8File $stateFile ($state | ConvertTo-Json)
    } elseif ($Mode -eq 'Disable') {
        if (-not $state -or -not $state.Active) { throw 'No managed PUBG preset is active; no files changed.' }
        Write-Utf8File $configFile "$script:Marker`r`n# Bypass: no processing. Use Enable-PUBG to turn the preset back on.`r`n"
    } else {
        if (-not $state -or -not $state.Active) { throw 'No active backup to restore; no files changed.' }
        if ($state.OriginalExisted) {
            if (-not (Test-Path -LiteralPath $state.Backup -PathType Leaf)) { throw 'The original backup is missing; no files changed.' }
            Copy-Item -LiteralPath $state.Backup -Destination $configFile -Force
        } else {
            Remove-Item -LiteralPath $configFile -Force
        }
        $state.Active = $false
        Write-Utf8File $stateFile ($state | ConvertTo-Json)
    }
    return $state
}

# Reads which endpoint the managed config.txt is limited to, and whether processing is on.
function Get-ConfiguredDevice([string]$Directory) {
    $configFile = Join-Path $Directory 'config.txt'
    $stateFile = Join-Path $Directory '.pubg-apo-state.json'
    $state = if (Test-Path -LiteralPath $stateFile) { Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } else { $null }
    $text = if (Test-Path -LiteralPath $configFile) { [IO.File]::ReadAllText($configFile) } else { '' }
    $match = [regex]::Match($text, '(?m)^\s*Device:\s*(\{[0-9a-fA-F-]{36}\})')
    $id = if ($match.Success) { $match.Groups[1].Value } elseif ($state) { $state.DeviceId } else { $null }
    [pscustomobject]@{
        Managed   = [bool]($state -and $state.Active)
        Processing = [bool]($text.StartsWith($script:Marker) -and $text -match '(?m)^\s*Include:\s*pubg-cloudiii\.txt')
        DeviceId  = Format-DeviceId $id
        Backup    = if ($state) { $state.Backup } else { $null }
    }
}

function Get-PlaybackDevices {
    foreach ($endpoint in Get-ChildItem -LiteralPath $script:RenderRoot) {
        if (((Get-ItemProperty -LiteralPath $endpoint.PSPath).DeviceState -band 15) -ne 1) { continue }
        $properties = Get-ItemProperty -LiteralPath ($endpoint.PSPath + '\Properties')
        [pscustomobject]@{
            Id = $endpoint.PSChildName
            Name = [string]$properties.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
            Connector = [string]$properties.'{a45c254e-df1c-4efd-8020-67d146a850e0},2'
            ApoInstalled = Test-Path -LiteralPath ($script:ApoKey + '\Child APOs\' + $endpoint.PSChildName)
        }
    }
}

function Assert-X64Plugin([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw 'ReaComp is not a Windows DLL.' }
        $reader.BaseStream.Position = 0x3C
        $headerOffset = $reader.ReadInt32()
        if ($headerOffset -lt 64 -or $headerOffset -gt $reader.BaseStream.Length - 6) { throw 'ReaComp DLL has an invalid header.' }
        $reader.BaseStream.Position = $headerOffset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'This preset needs the ReaPlugs x64 build. Install the 64-bit download first.' }
    } finally { $reader.Dispose() }
}

if (-not ('PubgAudio' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPubgDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IPubgDevice device);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IPubgDevice device);
}
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPubgDevice {
    [PreserveSig] int Activate(ref Guid iid, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
    [PreserveSig] int OpenPropertyStore(int access, out IntPtr store);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
}
[ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPubgAudioClient {
    [PreserveSig] int Initialize(int shareMode, int flags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long latency);
    [PreserveSig] int GetCurrentPadding(out uint padding);
    [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
}
[ComImport, Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPubgRenderClient {
    [PreserveSig] int GetBuffer(uint frames, out IntPtr data);
    [PreserveSig] int ReleaseBuffer(uint frames, int flags);
}
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class PubgDeviceEnumerator {}
public static class PubgAudio {
    static void Check(int hr, string step) { if (hr != 0) throw new InvalidOperationException(step + " failed: 0x" + hr.ToString("X8")); }
    // Windows default playback endpoint (console role), or null.
    public static string RenderId() {
        var enumerator = (IPubgDeviceEnumerator)new PubgDeviceEnumerator();
        IPubgDevice device;
        if (enumerator.GetDefaultAudioEndpoint(0, 0, out device) != 0 || device == null) return null;
        string id;
        return device.GetId(out id) == 0 ? id : null;
    }
    // Plays a sine tone in shared mode on one endpoint, whatever the Windows default device is.
    public static void PlayTone(string endpointId, double seconds, double amplitude) {
        var enumerator = (IPubgDeviceEnumerator)new PubgDeviceEnumerator();
        IPubgDevice device;
        Check(enumerator.GetDevice(endpointId, out device), "GetDevice");
        Guid clientIid = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        object instance;
        Check(device.Activate(ref clientIid, 23, IntPtr.Zero, out instance), "Activate");
        var client = (IPubgAudioClient)instance;
        IntPtr format;
        Check(client.GetMixFormat(out format), "GetMixFormat");
        try {
            int tag = (ushort)Marshal.ReadInt16(format, 0);
            int channels = Marshal.ReadInt16(format, 2);
            int rate = Marshal.ReadInt32(format, 4);
            int bits = Marshal.ReadInt16(format, 14);
            bool isFloat = tag == 3 || (tag == 0xFFFE && Marshal.ReadInt32(format, 24) == 3);
            if (!(isFloat && bits == 32) && !(!isFloat && bits == 16)) throw new InvalidOperationException("Unsupported mix format: tag " + tag + ", " + bits + " bit");
            Check(client.Initialize(0, 0, 2000000, 0, format, IntPtr.Zero), "Initialize");
            uint bufferFrames;
            Check(client.GetBufferSize(out bufferFrames), "GetBufferSize");
            Guid renderIid = new Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2");
            object service;
            Check(client.GetService(ref renderIid, out service), "GetService");
            var render = (IPubgRenderClient)service;
            long total = (long)(seconds * rate), written = 0;
            Check(client.Start(), "Start");
            while (written < total) {
                uint padding;
                Check(client.GetCurrentPadding(out padding), "GetCurrentPadding");
                int frames = (int)Math.Min((long)(bufferFrames - padding), total - written);
                if (frames <= 0) { Thread.Sleep(10); continue; }
                IntPtr data;
                Check(render.GetBuffer((uint)frames, out data), "GetBuffer");
                if (isFloat) {
                    var samples = new float[frames * channels];
                    for (int i = 0; i < frames; i++) {
                        float v = (float)(amplitude * Math.Sin(2 * Math.PI * 1000 * (written + i) / rate));
                        for (int c = 0; c < channels; c++) samples[i * channels + c] = v;
                    }
                    Marshal.Copy(samples, 0, data, samples.Length);
                } else {
                    var samples = new short[frames * channels];
                    for (int i = 0; i < frames; i++) {
                        short v = (short)(32767 * amplitude * Math.Sin(2 * Math.PI * 1000 * (written + i) / rate));
                        for (int c = 0; c < channels; c++) samples[i * channels + c] = v;
                    }
                    Marshal.Copy(samples, 0, data, samples.Length);
                }
                Check(render.ReleaseBuffer((uint)frames, 0), "ReleaseBuffer");
                written += frames;
            }
            Thread.Sleep((int)(1000.0 * bufferFrames / rate) + 100);
            client.Stop();
        } finally { Marshal.FreeCoTaskMem(format); }
    }
}
'@
}

function Get-DefaultPlaybackId {
    try {
        $raw = [PubgAudio]::RenderId()
        if ($raw -match '(\{[0-9a-fA-F-]{36}\})$') { return Format-DeviceId $Matches[1] }
    } catch { }
    return $null
}

# Pure check used by Status/Verify and by the regression test.
function Get-PubgIssues {
    param($Configured, [object[]]$Devices, [string]$DefaultId)
    $issues = @()
    if (-not $Configured.Managed) { return @('The PUBG preset is not enabled. Run Enable-PUBG.cmd.') }
    if (-not $Configured.Processing) { $issues += 'The preset is switched off (Disable-PUBG was run). Run Enable-PUBG.cmd to turn it on.' }
    $target = @($Devices | Where-Object { $_.Id -eq $Configured.DeviceId })
    if ($target.Count -eq 0) {
        $same = @($Devices | Where-Object { $_.Name -eq $script:HeadphoneName })
        $hint = if ($same.Count -gt 0) { " Windows now shows $($script:HeadphoneName) as $($same[0].Id)." } else { '' }
        $issues += "The headphone in the preset ($($Configured.DeviceId)) is not connected. Windows re-creates the device after a USB port change or driver update.$hint Run Enable-PUBG.cmd again."
    } else {
        if (-not $target[0].ApoInstalled) { $issues += "Equalizer APO is not installed on $($target[0].Name). Run Enable-PUBG.cmd; it opens Device Selector for this device." }
    }
    return $issues
}

# Things that do not break the preset but decide whether a game actually uses it.
function Get-PubgWarnings {
    param($Configured, [object[]]$Devices, [string]$DefaultId)
    $target = @($Devices | Where-Object { $_.Id -eq $Configured.DeviceId })
    if ($target.Count -eq 0 -or -not $DefaultId -or $DefaultId -eq $Configured.DeviceId) { return @() }
    $default = @($Devices | Where-Object { $_.Id -eq $DefaultId })
    $name = if ($default.Count -gt 0) { $default[0].Name } else { $DefaultId }
    return @("Windows default playback device is '$name', not '$($target[0].Name)'. Switch output to the headphone before playing, or PUBG skips the preset.")
}

# Pure parser for the Equalizer APO trace log written during Verify.
function Get-TraceSummary([string]$Text, [string]$Id) {
    $guid = [regex]::Escape((Format-DeviceId $Id).Trim('{}'))
    [pscustomobject]@{
        DeviceMatched = [regex]::IsMatch($Text, 'Matching pattern "\{?' + $guid + '\}?" with device "[^"\r\n]*\{' + $guid + '\}"', 'IgnoreCase')
        PluginLoaded  = [regex]::IsMatch($Text, 'Loaded library [^\r\n]*reacomp-standalone\.dll', 'IgnoreCase')
        Errors        = @([regex]::Matches($Text, '(?m)^.*\((ERROR|CRITICAL)\).*$') | ForEach-Object { $_.Value.Trim() })
    }
}

# Restarts the audio service with APO tracing on, plays a quiet tone on the headphone itself, returns the new log text.
function Invoke-LiveTrace([string]$EndpointId) {
    $before = (Get-ItemProperty -LiteralPath $script:ApoKey).EnableTrace
    $offset = if (Test-Path -LiteralPath $script:TraceLog) { (Get-Item -LiteralPath $script:TraceLog).Length } else { 0 }
    try {
        Set-ItemProperty -LiteralPath $script:ApoKey -Name EnableTrace -Value 'true'
        $dependents = @((Get-Service Audiosrv).DependentServices | Where-Object { $_.Status -eq 'Running' })
        Restart-Service -Name Audiosrv -Force
        foreach ($dependent in $dependents) { Start-Service -Name $dependent.Name -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 1
        [PubgAudio]::PlayTone('{0.0.0.00000000}.' + (Format-DeviceId $EndpointId), 1.0, 0.02)
        Start-Sleep -Milliseconds 500
    } finally {
        if ($null -eq $before) { Remove-ItemProperty -LiteralPath $script:ApoKey -Name EnableTrace -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -LiteralPath $script:ApoKey -Name EnableTrace -Value $before }
    }
    if (-not (Test-Path -LiteralPath $script:TraceLog)) { return '' }
    $bytes = [IO.File]::ReadAllBytes($script:TraceLog)
    if ($offset -gt $bytes.Length) { $offset = 0 }
    return [Text.Encoding]::UTF8.GetString($bytes, [int]$offset, $bytes.Length - [int]$offset)
}

function Show-Status([string]$ConfigDir) {
    $configured = Get-ConfiguredDevice $ConfigDir
    $devices = @(Get-PlaybackDevices)
    $defaultId = Get-DefaultPlaybackId
    $target = @($devices | Where-Object { $_.Id -eq $configured.DeviceId })
    Write-Host ('Preset enabled : ' + $configured.Managed + ' (processing on: ' + $configured.Processing + ')')
    Write-Host ('Preset type    : ' + (Get-ActivePresetName $ConfigDir))
    Write-Host ('Preset device  : ' + $(if ($target.Count) { $target[0].Name + ' ' } else { '' }) + $configured.DeviceId)
    foreach ($device in $devices | Where-Object { $_.Name -eq $script:HeadphoneName }) {
        Write-Host ('Connected      : ' + $device.Name + ' ' + $device.Id + ' (APO installed: ' + $device.ApoInstalled + ')')
    }
    if ($defaultId) {
        $default = @($devices | Where-Object { $_.Id -eq $defaultId })
        Write-Host ('Default output : ' + $(if ($default.Count) { $default[0].Name + ' ' } else { '' }) + $defaultId)
    }
    $issues = @(Get-PubgIssues $configured $devices $defaultId)
    $warnings = @(Get-PubgWarnings $configured $devices $defaultId)
    if ($issues.Count -eq 0) { Write-Host 'Setup check    : OK' -ForegroundColor Green }
    else { foreach ($issue in $issues) { Write-Host ('PROBLEM: ' + $issue) -ForegroundColor Yellow } }
    foreach ($warning in $warnings) { Write-Host ('NOTE: ' + $warning) -ForegroundColor Cyan }
    return [pscustomobject]@{Configured=$configured; Issues=$issues; Warnings=$warnings}
}

# Dot-sourcing loads the same functions used by the regression checks.
if ($MyInvocation.InvocationName -eq '.') { return }
$resultCode = 0
try {
    if ($Action -ne 'Status') {
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $admin) {
            $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1}' -f $PSCommandPath,$Action
            if ($DeviceId) { $arguments += ' -DeviceId ' + $DeviceId }
            $arguments += ' -Preset ' + $Preset
            if ($Pause) { $arguments += ' -Pause' }
            $child = Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -PassThru -Wait
            exit $child.ExitCode
        }
    }
    $apo = Get-ItemProperty -LiteralPath $script:ApoKey -ErrorAction Stop
    $configDir = [IO.Path]::GetFullPath([string]$apo.ConfigPath)
    if (-not (Test-Path -LiteralPath $configDir -PathType Container)) { throw 'Equalizer APO config folder not found. Finish the official installation first.' }
    if ($Action -eq 'Status') {
        Write-Host ('APO: ' + $apo.InstallPath)
        Write-Host ('Config: ' + $configDir)
        $null = Show-Status $configDir
    } elseif ($Action -eq 'Verify') {
        $status = Show-Status $configDir
        if ($status.Issues.Count -gt 0) { throw 'Fix the problems above first, then run Check-PUBG.cmd again.' }
        if (Get-Process -Name TslGame -ErrorAction SilentlyContinue) { throw 'Close PUBG first: this check restarts the Windows audio service.' }
        Write-Host 'Live check: restarting the audio service and playing a quiet 1-second tone on the headphone...'
        Write-Host 'Programs already playing sound (video, browser, voice chat) may need pause/play or a restart afterwards.' -ForegroundColor Cyan
        $summary = Get-TraceSummary (Invoke-LiveTrace $status.Configured.DeviceId) $status.Configured.DeviceId
        foreach ($line in $summary.Errors) { Write-Host ('APO error: ' + $line) -ForegroundColor Red }
        if ($summary.DeviceMatched -and $summary.PluginLoaded -and $summary.Errors.Count -eq 0) {
            Write-Host 'LIVE CHECK PASSED: Windows applied the preset to the headphone and loaded ReaComp.' -ForegroundColor Green
        } else {
            if (-not $summary.DeviceMatched) { Write-Host 'LIVE CHECK FAILED: the audio engine did not apply the preset to the headphone. Reboot if Device Selector asked for it, then run Enable-PUBG again.' -ForegroundColor Red }
            if (-not $summary.PluginLoaded) { Write-Host 'LIVE CHECK FAILED: ReaComp was not loaded. Reinstall ReaPlugs x64 in its default folder.' -ForegroundColor Red }
            $resultCode = 1
        }
    } else {
        $template = Get-PresetTemplate (Split-Path $PSScriptRoot -Parent) $Preset
        $plugin = @(
            (Join-Path $env:ProgramFiles 'VSTPlugins\ReaPlugs\reacomp-standalone.dll'),
            (Join-Path $apo.InstallPath 'VSTPlugins\ReaPlugs\reacomp-standalone.dll'),
            (Join-Path $apo.InstallPath 'plugins\reacomp-standalone.dll')
        ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if ($Action -eq 'Enable') {
            if (-not $plugin) { throw 'Install ReaPlugs x64 in its default VST folder, then try again.' }
            Assert-X64Plugin $plugin
            $devices = @(Get-PlaybackDevices | Sort-Object Name,Id)
            if ($DeviceId) {
                $wanted = Format-DeviceId $DeviceId
                $selected = $devices | Where-Object { $_.Id -eq $wanted }
            } else {
                $hyperx = @($devices | Where-Object { $_.Name -eq $script:HeadphoneName })
                if ($hyperx.Count -eq 1) { $selected = $hyperx[0] }
                else {
                    if ($devices.Count -eq 0) { throw 'No active playback devices found. Connect your headphones first.' }
                    for ($i=0; $i -lt $devices.Count; $i++) { Write-Host ('{0}. {1} ({2})' -f ($i+1),$devices[$i].Name,$devices[$i].Connector) }
                    $choice = Read-Host 'Choose your HEADPHONE playback device number'
                    if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $devices.Count) { throw 'Invalid selection; no files changed.' }
                    $selected = $devices[[int]$choice - 1]
                }
            }
            if (-not $selected) { throw 'The requested playback device is not connected; no files changed.' }
            Write-Host ('Headphones: ' + $selected.Name + ' ' + $selected.Id)
            $previous = Get-ConfiguredDevice $configDir
            if ($previous.Managed -and $previous.DeviceId -and $previous.DeviceId -ne (Format-DeviceId $selected.Id)) {
                Write-Host ('Headphone ID changed since last Enable: ' + $previous.DeviceId + ' -> ' + $selected.Id) -ForegroundColor Yellow
            }
            if (-not $selected.ApoInstalled) {
                Start-Process -FilePath (Join-Path $apo.InstallPath 'DeviceSelector.exe') -WorkingDirectory $apo.InstallPath -WindowStyle Normal
                throw 'Equalizer APO is not installed on this headphone yet (first use, new USB port or driver update). In Device Selector tick this HEADPHONE under Playback devices, apply it, reboot if asked, then run Enable-PUBG again. No preset written yet.'
            }
            $state = Set-PubgConfiguration $configDir Enable $selected.Id $template $plugin
            Write-Host ('Preset written: ' + $Preset + '. It affects all sound played through this selected endpoint, including music and voice chat.')
            $null = Show-Status $configDir
            Write-Host 'Run Check-PUBG.cmd (with PUBG closed) to confirm the effect is live; this message alone does not prove it.'
        } else {
            $state = Set-PubgConfiguration -Directory $configDir -Mode $Action
            Write-Host ($Action + ' completed.')
        }
        if ($state.Backup) { Write-Host ('Original config backup: ' + $state.Backup) }
    }
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    $resultCode = 1
}
if ($Pause) { $null = Read-Host 'Press Enter to close' }
exit $resultCode
