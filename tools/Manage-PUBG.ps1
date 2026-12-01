[CmdletBinding()]
param(
    [ValidateSet('Enable','Disable','Restore','Status','Verify','Select','Tune')][string]$Action = 'Status',
    [ValidatePattern('^\{?[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\}?$')][string]$DeviceId,
    [ValidateSet('Distance','QuietSteps','Custom')][string]$Preset = 'Distance',
    [switch]$Pause
)
$ErrorActionPreference = 'Stop'
$script:Marker = '# Managed by pubg-equalizer-apo'
$script:DefaultHeadphoneName = 'HyperX Cloud III'
$script:ApoKey = 'HKLM:\SOFTWARE\EqualizerAPO'
$script:RenderRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
$script:TraceLog = Join-Path $env:windir 'ServiceProfiles\LocalService\AppData\Local\Temp\EqualizerAPO.log'
$script:PresetFiles = [ordered]@{ Distance = 'PUBG-CloudIII.txt'; QuietSteps = 'PUBG-CloudIII-QuietSteps.txt' }
$script:ConflictServicePatterns = @(
    @{ Pattern = '^NahimicService$|^A-Volute'; Label = 'Nahimic / A-Volute' },
    @{ Pattern = '^FxSound'; Label = 'FxSound' },
    @{ Pattern = '^SteelSeriesGG|^Sonar'; Label = 'SteelSeries Sonar / GG' },
    @{ Pattern = '^DolbyDAXAPI|^Dolby'; Label = 'Dolby Audio / Atmos' },
    @{ Pattern = '^Razer.*Audio|^THX'; Label = 'Razer / THX Spatial' },
    @{ Pattern = '^Creative.*Audio|^CTAudSvc'; Label = 'Creative Sound Blaster' }
)
$script:VirtualEndpointKeywords = @('FxSound', 'SteelSeries Sonar', 'VoiceMeeter', 'THX Spatial')

function Get-PresetTemplate([string]$ProjectRoot, [string]$Name) {
    if (-not $script:PresetFiles.Contains($Name)) { throw "Built-in preset '$Name' does not exist." }
    return Join-Path $ProjectRoot ('presets\' + $script:PresetFiles[$Name])
}

function Write-Utf8File([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

function Format-DeviceId([string]$Id) {
    if (-not $Id) { return $null }
    return ([Guid]::Parse($Id)).ToString('B')
}

function Format-Invariant([double]$Value, [int]$Decimals = 8) {
    return ([Math]::Round($Value, $Decimals)).ToString('0.########', [Globalization.CultureInfo]::InvariantCulture)
}

# Default physical parameters matching the verified Distance and QuietSteps presets.
function Get-DefaultProfileSettings([ValidateSet('Distance','QuietSteps')][string]$Base = 'Distance') {
    if ($Base -eq 'QuietSteps') {
        return [ordered]@{
            Base            = 'QuietSteps'
            HighPassEnabled = $false
            HighPassHz      = 70
            EqEnabled       = $false
            EqFreqHz        = 3200
            EqGainDb        = 3.0
            EqQ             = 0.9
            ThreshDb        = -18.0
            Ratio           = 4.0
            ReleaseMs       = 80.0
            KneeDb          = 3.0
            WetDb           = 3.0
            ChannelMode     = 'L R'
        }
    }
    return [ordered]@{
        Base            = 'Distance'
        HighPassEnabled = $false
        HighPassHz      = 70
        EqEnabled       = $true
        EqFreqHz        = 3200
        EqGainDb        = 3.0
        EqQ             = 0.9
        ThreshDb        = -6.0
        Ratio           = 20.0
        ReleaseMs       = 50.0
        KneeDb          = 2.0
        WetDb           = 0.0
        ChannelMode     = 'L R'
    }
}

# Converts user-friendly audio units into verified ReaComp normalized float values.
function ConvertTo-ReaCompParams($Settings) {
    $threshDb = [double]$Settings.ThreshDb
    $ratio = [double]$Settings.Ratio
    $releaseMs = [double]$Settings.ReleaseMs
    $kneeDb = [double]$Settings.KneeDb
    $wetDb = [double]$Settings.WetDb
    if ($threshDb -lt -60 -or $threshDb -gt 0) { throw 'Threshold must be between -60 and 0 dB.' }
    if ($ratio -lt 1 -or $ratio -gt 100) { throw 'Ratio must be between 1 and 100.' }
    if ($releaseMs -lt 1 -or $releaseMs -gt 5000) { throw 'Release must be between 1 and 5000 ms.' }
    if ($kneeDb -lt 0 -or $kneeDb -gt 24) { throw 'Knee must be between 0 and 24 dB.' }
    if ($wetDb -lt -24 -or $wetDb -gt 12) { throw 'Wet gain must be between -24 and +12 dB.' }
    return [pscustomobject]@{
        Thresh  = Format-Invariant ([Math]::Pow(10.0, $threshDb / 20.0))
        Ratio   = Format-Invariant (($ratio - 1.0) / 99.0)
        Release = Format-Invariant ($releaseMs / 5000.0)
        Knee    = Format-Invariant ($kneeDb / 24.0)
        Wet     = Format-Invariant ([Math]::Pow(10.0, $wetDb / 20.0))
    }
}

# Builds a standard Equalizer APO + ReaComp preset file from human-readable settings.
function Build-CustomPresetText($Settings, [string]$PluginPath = 'C:\Program Files\VSTPlugins\ReaPlugs\reacomp-standalone.dll') {
    $hpHz = [int]$Settings.HighPassHz
    $eqHz = [int]$Settings.EqFreqHz
    $eqGain = [double]$Settings.EqGainDb
    $eqQ = [double]$Settings.EqQ
    if ($Settings.HighPassEnabled -and ($hpHz -lt 20 -or $hpHz -gt 300)) { throw 'High-pass frequency must be between 20 and 300 Hz.' }
    if ($Settings.EqEnabled) {
        if ($eqHz -lt 200 -or $eqHz -gt 16000) { throw 'EQ frequency must be between 200 and 16000 Hz.' }
        if ($eqGain -lt -12 -or $eqGain -gt 12) { throw 'EQ gain must be between -12 and +12 dB.' }
        if ($eqQ -lt 0.2 -or $eqQ -gt 10) { throw 'EQ Q must be between 0.2 and 10.' }
    }
    $chan = if ($Settings.ChannelMode -eq 'all') { 'all' } else { 'L R' }
    $norm = ConvertTo-ReaCompParams $Settings
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# PUBG preset: Custom - personal profile (base: $($Settings.Base), channels: $chan).")
    $lines.Add('# Generated by pubg-equalizer-apo; edit via Tune-PUBG.cmd.')
    $lines.Add("# ReaComp: thresh $($Settings.ThreshDb) dB; ratio $($Settings.Ratio):1; attack 0 ms; release $($Settings.ReleaseMs) ms; knee $($Settings.KneeDb) dB; wet $($Settings.WetDb) dB.")
    if ($Settings.HighPassEnabled) { $lines.Add("Filter: ON HP Fc $hpHz Hz") }
    if ($Settings.EqEnabled) {
        $lines.Add("Filter: ON PK Fc $eqHz Hz Gain $(Format-Invariant $eqGain 2) dB Q $(Format-Invariant $eqQ 2)")
    }
    $lines.Add("VSTPlugin: Library `"$PluginPath`" Thresh $($norm.Thresh) Ratio $($norm.Ratio) Attack 0 Release $($norm.Release) Pre-comp 0 resvd 0 Lowpass 1 Hipass 0 SignIn 0 AudIn 0 Dry 0 Wet $($norm.Wet) PreviewF 0 `"RMS size`" 0 Knee $($norm.Knee) AutoMkUp 0 AutoRel 0 ClsAttk 1 AntiAls 0")
    return ($lines -join "`r`n") + "`r`n"
}

function Resolve-PresetText([string]$RawText, [string]$Plugin) {
    $replaced = [regex]::Replace($RawText, '(?im)^VSTPlugin:\s*Library\s+"[^"]*"', { param($m) 'VSTPlugin: Library "' + $Plugin + '"' })
    if (-not $replaced.Contains($Plugin)) { throw 'Preset template does not contain a valid VSTPlugin Library line.' }
    return $replaced
}

function Get-DeviceProfilePath([string]$Directory, [string]$DeviceId) {
    $guid = (Format-DeviceId $DeviceId).Trim('{}').ToLowerInvariant()
    return Join-Path (Join-Path $Directory 'pubg-profiles') ($guid + '.json')
}

function Save-DeviceProfile([string]$Directory, [string]$DeviceId, [string]$DeviceName, $Settings) {
    $path = Get-DeviceProfilePath $Directory $DeviceId
    $dir = Split-Path $path -Parent
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
    $record = [ordered]@{
        Version         = 1
        DeviceId        = Format-DeviceId $DeviceId
        DeviceName      = $DeviceName
        UpdatedAt       = (Get-Date).ToString('o')
        Base            = [string]$Settings.Base
        HighPassEnabled = [bool]$Settings.HighPassEnabled
        HighPassHz      = [int]$Settings.HighPassHz
        EqEnabled       = [bool]$Settings.EqEnabled
        EqFreqHz        = [int]$Settings.EqFreqHz
        EqGainDb        = [double]$Settings.EqGainDb
        EqQ             = [double]$Settings.EqQ
        ThreshDb        = [double]$Settings.ThreshDb
        Ratio           = [double]$Settings.Ratio
        ReleaseMs       = [double]$Settings.ReleaseMs
        KneeDb          = [double]$Settings.KneeDb
        WetDb           = [double]$Settings.WetDb
        ChannelMode     = if ($Settings.ChannelMode -eq 'all') { 'all' } else { 'L R' }
    }
    Write-Utf8File $path ($record | ConvertTo-Json)
    return $path
}

function Get-DeviceProfile([string]$Directory, [string]$DeviceId, [string]$DeviceName = '') {
    if ($DeviceId) {
        $path = Get-DeviceProfilePath $Directory $DeviceId
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            return Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        }
    }
    if ($DeviceName) {
        $dir = Join-Path $Directory 'pubg-profiles'
        if (Test-Path -LiteralPath $dir -PathType Container) {
            $matches = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' | ForEach-Object {
                Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
            } | Where-Object { $_.DeviceName -eq $DeviceName } | Sort-Object UpdatedAt -Descending)
            if ($matches.Count -gt 0) { return $matches[0] }
        }
    }
    return $null
}

# Name of the preset currently written to the APO config folder, preferring state metadata.
function Get-ActivePresetName([string]$Directory) {
    $stateFile = Join-Path $Directory '.pubg-apo-state.json'
    if (Test-Path -LiteralPath $stateFile) {
        $state = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
        if ($state -and $state.Active -and $state.PSObject.Properties['Preset'] -and $state.Preset) {
            return [string]$state.Preset
        }
    }
    $profileFile = Join-Path $Directory 'pubg-cloudiii.txt'
    if (-not (Test-Path -LiteralPath $profileFile)) { return '(none)' }
    $first = @(Get-Content -LiteralPath $profileFile -TotalCount 1)[0]
    if ($first -match '^# PUBG preset: (\w+)') { return $Matches[1] }
    return '(older preset without a name)'
}

function Set-PubgConfiguration {
    param(
        [string]$Directory,
        [ValidateSet('Enable','Disable','Restore')][string]$Mode,
        [string]$SelectedDevice,
        [string]$Template,
        [string]$Plugin,
        [string]$DeviceName = '',
        [ValidateSet('Distance','QuietSteps','Custom')][string]$PresetName = 'Distance',
        [ValidateSet('L R','all')][string]$ChannelMode = 'L R',
        [string]$PresetContent = ''
    )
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
        if ($PresetContent) {
            $preset = Resolve-PresetText $PresetContent $Plugin
        } else {
            if (-not (Test-Path -LiteralPath $Template -PathType Leaf)) { throw 'Preset file is missing; no configuration changed.' }
            $preset = Resolve-PresetText ([IO.File]::ReadAllText($Template)) $Plugin
        }
        $backupExisted = $false
        $backupPath = $null
        if (-not $state -or -not $state.Active) {
            $backupDir = Join-Path $Directory 'pubg-backups'
            $null = New-Item -ItemType Directory -Path $backupDir -Force
            $backupExisted = Test-Path -LiteralPath $configFile -PathType Leaf
            $backupPath = Join-Path $backupDir ('config-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.txt')
            if ($backupExisted) { Copy-Item -LiteralPath $configFile -Destination $backupPath }
        } else {
            $backupExisted = [bool]$state.OriginalExisted
            $backupPath = $state.Backup
        }
        $nextState = [pscustomobject]@{
            Version         = 2
            Active          = $true
            OriginalExisted = $backupExisted
            Backup          = $backupPath
            DeviceId        = $id
            DeviceName      = $DeviceName
            Preset          = $PresetName
            ChannelMode     = $ChannelMode
        }
        Write-Utf8File $profileFile $preset
        $root = "$script:Marker`r`n# Applies to one playback endpoint only.`r`nDevice: $id`r`nChannel: $ChannelMode`r`nInclude: pubg-cloudiii.txt`r`n"
        Write-Utf8File $configFile $root
        Write-Utf8File $stateFile ($nextState | ConvertTo-Json)
        return $nextState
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

# Reads managed config.txt and v1/v2 state metadata.
function Get-ConfiguredDevice([string]$Directory) {
    $configFile = Join-Path $Directory 'config.txt'
    $stateFile = Join-Path $Directory '.pubg-apo-state.json'
    $state = if (Test-Path -LiteralPath $stateFile) { Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json } else { $null }
    $text = if (Test-Path -LiteralPath $configFile) { [IO.File]::ReadAllText($configFile) } else { '' }
    $match = [regex]::Match($text, '(?m)^\s*Device:\s*(\{[0-9a-fA-F-]{36}\})')
    $chanMatch = [regex]::Match($text, '(?m)^\s*Channel:\s*(.+?)\s*$')
    $id = if ($match.Success) { $match.Groups[1].Value } elseif ($state) { $state.DeviceId } else { $null }
    $savedName = if ($state -and $state.PSObject.Properties['DeviceName']) { [string]$state.DeviceName } else { $null }
    $savedPreset = if ($state -and $state.PSObject.Properties['Preset'] -and $state.Preset) { [string]$state.Preset } else { Get-ActivePresetName $Directory }
    $channelMode = if ($chanMatch.Success) { $chanMatch.Groups[1].Value.Trim() } elseif ($state -and $state.PSObject.Properties['ChannelMode'] -and $state.ChannelMode) { [string]$state.ChannelMode } else { 'L R' }
    [pscustomobject]@{
        Managed     = [bool]($state -and $state.Active)
        Processing  = [bool]($text.StartsWith($script:Marker) -and $text -match '(?m)^\s*Include:\s*pubg-cloudiii\.txt')
        DeviceId    = Format-DeviceId $id
        DeviceName  = $savedName
        Preset      = $savedPreset
        ChannelMode = $channelMode
        Backup      = if ($state) { $state.Backup } else { $null }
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
    public static string RenderId(int role) {
        var enumerator = (IPubgDeviceEnumerator)new PubgDeviceEnumerator();
        IPubgDevice device = null;
        try {
            if (enumerator.GetDefaultAudioEndpoint(0, role, out device) != 0 || device == null) return null;
            string id;
            return device.GetId(out id) == 0 ? id : null;
        } finally {
            if (device != null && Marshal.IsComObject(device)) Marshal.ReleaseComObject(device);
            if (Marshal.IsComObject(enumerator)) Marshal.ReleaseComObject(enumerator);
        }
    }
    public static string GetFormatInfo(string endpointId) {
        var enumerator = (IPubgDeviceEnumerator)new PubgDeviceEnumerator();
        IPubgDevice device = null;
        object instance = null;
        IntPtr format = IntPtr.Zero;
        try {
            if (enumerator.GetDevice(endpointId, out device) != 0 || device == null) return null;
            Guid clientIid = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
            if (device.Activate(ref clientIid, 23, IntPtr.Zero, out instance) != 0 || instance == null) return null;
            var client = (IPubgAudioClient)instance;
            if (client.GetMixFormat(out format) != 0 || format == IntPtr.Zero) return null;
            int channels = Marshal.ReadInt16(format, 2);
            int rate = Marshal.ReadInt32(format, 4);
            return channels + "|" + rate;
        } finally {
            if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format);
            if (instance != null && Marshal.IsComObject(instance)) Marshal.ReleaseComObject(instance);
            if (device != null && Marshal.IsComObject(device)) Marshal.ReleaseComObject(device);
            if (Marshal.IsComObject(enumerator)) Marshal.ReleaseComObject(enumerator);
        }
    }
    public static void PlayTone(string endpointId, double seconds, double amplitude) {
        var enumerator = (IPubgDeviceEnumerator)new PubgDeviceEnumerator();
        IPubgDevice device = null;
        object instance = null;
        object service = null;
        IntPtr format = IntPtr.Zero;
        try {
            Check(enumerator.GetDevice(endpointId, out device), "GetDevice");
            Guid clientIid = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
            Check(device.Activate(ref clientIid, 23, IntPtr.Zero, out instance), "Activate");
            var client = (IPubgAudioClient)instance;
            Check(client.GetMixFormat(out format), "GetMixFormat");
            int tag = (ushort)Marshal.ReadInt16(format, 0);
            int channels = Marshal.ReadInt16(format, 2);
            int rate = Marshal.ReadInt32(format, 4);
            int bits = Marshal.ReadInt16(format, 14);
            int subFormat = (tag == 0xFFFE) ? Marshal.ReadInt32(format, 24) : 0;
            bool isFloat = (tag == 3) || (tag == 0xFFFE && subFormat == 3);
            bool isPcm = (tag == 1) || (tag == 0xFFFE && subFormat == 1);
            if (!(isFloat && bits == 32) && !(isPcm && (bits == 16 || bits == 24 || bits == 32))) {
                throw new InvalidOperationException("Unsupported mix format: tag " + tag + ", " + bits + " bit");
            }
            Check(client.Initialize(0, 0, 2000000, 0, format, IntPtr.Zero), "Initialize");
            uint bufferFrames;
            Check(client.GetBufferSize(out bufferFrames), "GetBufferSize");
            Guid renderIid = new Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2");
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
                } else if (bits == 16) {
                    var samples = new short[frames * channels];
                    for (int i = 0; i < frames; i++) {
                        short v = (short)(32767 * amplitude * Math.Sin(2 * Math.PI * 1000 * (written + i) / rate));
                        for (int c = 0; c < channels; c++) samples[i * channels + c] = v;
                    }
                    Marshal.Copy(samples, 0, data, samples.Length);
                } else if (bits == 24) {
                    var raw = new byte[frames * channels * 3];
                    int idx = 0;
                    for (int i = 0; i < frames; i++) {
                        int v = (int)(8388607 * amplitude * Math.Sin(2 * Math.PI * 1000 * (written + i) / rate));
                        byte b0 = (byte)(v & 0xFF), b1 = (byte)((v >> 8) & 0xFF), b2 = (byte)((v >> 16) & 0xFF);
                        for (int c = 0; c < channels; c++) { raw[idx++] = b0; raw[idx++] = b1; raw[idx++] = b2; }
                    }
                    Marshal.Copy(raw, 0, data, raw.Length);
                } else {
                    var samples = new int[frames * channels];
                    for (int i = 0; i < frames; i++) {
                        int v = (int)(2147483647.0 * amplitude * Math.Sin(2 * Math.PI * 1000 * (written + i) / rate));
                        for (int c = 0; c < channels; c++) samples[i * channels + c] = v;
                    }
                    Marshal.Copy(samples, 0, data, samples.Length);
                }
                Check(render.ReleaseBuffer((uint)frames, 0), "ReleaseBuffer");
                written += frames;
            }
            Thread.Sleep((int)(1000.0 * bufferFrames / rate) + 100);
            client.Stop();
        } finally {
            if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format);
            if (service != null && Marshal.IsComObject(service)) Marshal.ReleaseComObject(service);
            if (instance != null && Marshal.IsComObject(instance)) Marshal.ReleaseComObject(instance);
            if (device != null && Marshal.IsComObject(device)) Marshal.ReleaseComObject(device);
            if (Marshal.IsComObject(enumerator)) Marshal.ReleaseComObject(enumerator);
        }
    }
}
'@
}

function Get-DefaultPlaybackId([int]$Role = 0) {
    try {
        $raw = [PubgAudio]::RenderId($Role)
        if ($raw -match '(\{[0-9a-fA-F-]{36}\})$') { return Format-DeviceId $Matches[1] }
    } catch { }
    return $null
}

function Get-PlaybackDevices {
    foreach ($endpoint in Get-ChildItem -LiteralPath $script:RenderRoot) {
        if (((Get-ItemProperty -LiteralPath $endpoint.PSPath).DeviceState -band 15) -ne 1) { continue }
        $properties = Get-ItemProperty -LiteralPath ($endpoint.PSPath + '\Properties')
        $channels = $null
        $sampleRate = $null
        try {
            $fmt = [PubgAudio]::GetFormatInfo('{0.0.0.00000000}.' + $endpoint.PSChildName)
            if ($fmt -match '^(\d+)\|(\d+)$') {
                $channels = [int]$Matches[1]
                $sampleRate = [int]$Matches[2]
            }
        } catch { }
        [pscustomobject]@{
            Id           = $endpoint.PSChildName
            Name         = [string]$properties.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
            Connector    = [string]$properties.'{a45c254e-df1c-4efd-8020-67d146a850e0},2'
            ApoInstalled = Test-Path -LiteralPath ($script:ApoKey + '\Child APOs\' + $endpoint.PSChildName)
            Channels     = $channels
            SampleRate   = $sampleRate
        }
    }
}

function Get-EnableHint([string]$PresetName) {
    if ($PresetName -eq 'QuietSteps') { return 'Enable-PUBG-QuietSteps.cmd' }
    if ($PresetName -eq 'Custom') { return 'Tune-PUBG.cmd' }
    return 'Enable-PUBG.cmd'
}

# Pure diagnostic evaluator used by Status, Verify, and automated tests.
function Get-EnvironmentDiagnostics {
    param(
        $Configured,
        [object[]]$Devices,
        [string]$DefaultConsoleId,
        [string]$DefaultCommsId = $null,
        [string[]]$RunningServices = @()
    )
    $issues = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    $hintCmd = Get-EnableHint $Configured.Preset
    if (-not $Configured.Managed) {
        $issues.Add('The PUBG preset is not enabled. Run Enable-PUBG.cmd or Select-PUBG.cmd.')
        return [pscustomobject]@{ Issues = $issues.ToArray(); Warnings = $warnings.ToArray() }
    }
    if (-not $Configured.Processing) {
        $issues.Add("The preset ($($Configured.Preset)) is switched off. Run $hintCmd to turn it back on.")
    }
    $target = @($Devices | Where-Object { $_.Id -eq $Configured.DeviceId })
    if ($target.Count -eq 0) {
        $lookupName = if ($Configured.DeviceName) { $Configured.DeviceName } else { $script:DefaultHeadphoneName }
        $same = @($Devices | Where-Object { $_.Name -eq $lookupName })
        $hint = if ($same.Count -gt 0) { " Windows now shows $lookupName as $($same[0].Id)." } else { '' }
        $issues.Add("The configured headphone ($($Configured.DeviceId)) is not connected. Windows assigns a new ID after a USB port change or driver update.$hint Run Select-PUBG.cmd or $hintCmd.")
    } else {
        $dev = $target[0]
        if (-not $dev.ApoInstalled) {
            $issues.Add("Equalizer APO is not installed on $($dev.Name). Run $hintCmd or Select-PUBG.cmd; it opens Device Selector for this device.")
        }
        if ($DefaultConsoleId -and $DefaultConsoleId -ne $Configured.DeviceId) {
            $defDev = @($Devices | Where-Object { $_.Id -eq $DefaultConsoleId })
            $defName = if ($defDev.Count -gt 0) { $defDev[0].Name } else { $DefaultConsoleId }
            $warnings.Add("Windows default playback device is '$defName', not '$($dev.Name)'. Switch output to the headphone before playing, or PUBG skips the preset.")
        }
        if ($DefaultCommsId -and $DefaultCommsId -ne $Configured.DeviceId) {
            $comDev = @($Devices | Where-Object { $_.Id -eq $DefaultCommsId })
            $comName = if ($comDev.Count -gt 0) { $comDev[0].Name } else { $DefaultCommsId }
            $warnings.Add("Windows default communications device is '$comName', not '$($dev.Name)'. Voice chat apps may bypass this headphone.")
        }
        if ($dev.PSObject.Properties['Channels'] -and $dev.Channels -and [int]$dev.Channels -gt 2 -and $Configured.ChannelMode -ne 'all') {
            $warnings.Add("Target device runs in $($dev.Channels)-channel mode while the preset covers 'L R' only. Switch Windows speaker setup to Stereo (recommended for PUBG HRTF) or choose 'all' channels in Tune-PUBG.cmd.")
        }
    }
    $foundEnhancers = New-Object System.Collections.Generic.List[string]
    foreach ($svc in $RunningServices) {
        foreach ($rule in $script:ConflictServicePatterns) {
            if ($svc -match $rule.Pattern -and -not $foundEnhancers.Contains($rule.Label)) { $foundEnhancers.Add($rule.Label) }
        }
    }
    if ($foundEnhancers.Count -gt 0) {
        $warnings.Add(('Detected running audio enhancer service(s): ' + ($foundEnhancers -join ', ') + '. Disable extra EQ/compression/spatial surround in those apps to avoid double processing.'))
    }
    $virtualActive = @($Devices | Where-Object {
        $n = $_.Name + ' ' + $_.Connector
        $matched = $false
        foreach ($kw in $script:VirtualEndpointKeywords) { if ($n -like "*$kw*") { $matched = $true; break } }
        $matched
    } | ForEach-Object { $_.Name } | Select-Object -Unique)
    if ($virtualActive.Count -gt 0) {
        $warnings.Add(('Detected active virtual audio device(s): ' + ($virtualActive -join ', ') + '. Make sure PUBG and Windows output go straight to your physical headphone, not a virtual mixer.'))
    }
    return [pscustomobject]@{ Issues = $issues.ToArray(); Warnings = $warnings.ToArray() }
}

function Get-PubgIssues {
    param($Configured, [object[]]$Devices, [string]$DefaultId)
    $diag = Get-EnvironmentDiagnostics -Configured $Configured -Devices $Devices -DefaultConsoleId $DefaultId
    return @($diag.Issues)
}

function Get-PubgWarnings {
    param($Configured, [object[]]$Devices, [string]$DefaultId, [string]$DefaultCommsId = $null, [string[]]$RunningServices = @())
    $diag = Get-EnvironmentDiagnostics -Configured $Configured -Devices $Devices -DefaultConsoleId $DefaultId -DefaultCommsId $DefaultCommsId -RunningServices $RunningServices
    return @($diag.Warnings)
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

# Restarts the audio service with APO tracing on, waits until endpoint is ready, plays a quiet tone.
function Invoke-LiveTrace([string]$EndpointId) {
    $before = (Get-ItemProperty -LiteralPath $script:ApoKey).EnableTrace
    $offset = if (Test-Path -LiteralPath $script:TraceLog) { (Get-Item -LiteralPath $script:TraceLog).Length } else { 0 }
    try {
        Set-ItemProperty -LiteralPath $script:ApoKey -Name EnableTrace -Value 'true'
        $dependents = @((Get-Service Audiosrv).DependentServices | Where-Object { $_.Status -eq 'Running' })
        Restart-Service -Name Audiosrv -Force
        foreach ($dependent in $dependents) { Start-Service -Name $dependent.Name -ErrorAction SilentlyContinue }
        $fullId = '{0.0.0.00000000}.' + (Format-DeviceId $EndpointId)
        for ($attempt = 0; $attempt -lt 10; $attempt++) {
            Start-Sleep -Milliseconds 500
            if ([PubgAudio]::GetFormatInfo($fullId)) { break }
        }
        [PubgAudio]::PlayTone($fullId, 1.0, 0.02)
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
    $defaultConsole = Get-DefaultPlaybackId 0
    $defaultComms = Get-DefaultPlaybackId 2
    $runningServices = @((Get-Service | Where-Object { $_.Status -eq 'Running' }) | ForEach-Object { $_.Name })
    $target = @($devices | Where-Object { $_.Id -eq $configured.DeviceId })
    Write-Host ('Preset enabled : ' + $configured.Managed + ' (processing on: ' + $configured.Processing + ')')
    Write-Host ('Preset type    : ' + $configured.Preset + ' (channels: ' + $configured.ChannelMode + ')')
    Write-Host ('Preset device  : ' + $(if ($target.Count) { $target[0].Name + ' ' } else { if ($configured.DeviceName) { $configured.DeviceName + ' ' } else { '' } }) + $configured.DeviceId)
    $watchName = if ($configured.DeviceName) { $configured.DeviceName } else { $script:DefaultHeadphoneName }
    foreach ($device in $devices | Where-Object { $_.Name -eq $watchName -or $_.Id -eq $configured.DeviceId }) {
        $fmt = if ($device.Channels) { ", $($device.Channels)ch/$($device.SampleRate)Hz" } else { '' }
        Write-Host ('Connected      : ' + $device.Name + ' ' + $device.Id + ' (APO installed: ' + $device.ApoInstalled + $fmt + ')')
    }
    if ($defaultConsole) {
        $defC = @($devices | Where-Object { $_.Id -eq $defaultConsole })
        Write-Host ('Default output : ' + $(if ($defC.Count) { $defC[0].Name + ' ' } else { '' }) + $defaultConsole)
    }
    if ($defaultComms -and $defaultComms -ne $defaultConsole) {
        $defM = @($devices | Where-Object { $_.Id -eq $defaultComms })
        Write-Host ('Default comms  : ' + $(if ($defM.Count) { $defM[0].Name + ' ' } else { '' }) + $defaultComms)
    }
    $diag = Get-EnvironmentDiagnostics -Configured $configured -Devices $devices -DefaultConsoleId $defaultConsole -DefaultCommsId $defaultComms -RunningServices $runningServices
    if ($diag.Issues.Count -eq 0) { Write-Host 'Setup check    : OK' -ForegroundColor Green }
    else { foreach ($issue in $diag.Issues) { Write-Host ('PROBLEM: ' + $issue) -ForegroundColor Yellow } }
    foreach ($warning in $diag.Warnings) { Write-Host ('NOTE: ' + $warning) -ForegroundColor Cyan }
    return [pscustomobject]@{Configured=$configured; Issues=$diag.Issues; Warnings=$diag.Warnings; Devices=$devices}
}

function Find-ReaCompPlugin([string]$ApoInstallPath) {
    $plugin = @(
        (Join-Path $env:ProgramFiles 'VSTPlugins\ReaPlugs\reacomp-standalone.dll'),
        (Join-Path $ApoInstallPath 'VSTPlugins\ReaPlugs\reacomp-standalone.dll'),
        (Join-Path $ApoInstallPath 'plugins\reacomp-standalone.dll')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $plugin) { throw 'Install ReaPlugs x64 in its default VST folder, then try again.' }
    Assert-X64Plugin $plugin
    return $plugin
}

function Select-PlaybackDeviceInteractive {
    param(
        [object[]]$Devices,
        $Configured,
        [string]$DefaultConsoleId,
        [string]$DefaultCommsId,
        [string]$ExplicitDeviceId,
        [switch]$ForcePrompt
    )
    if ($Devices.Count -eq 0) { throw 'No active playback devices found. Connect your headphones first.' }
    $sorted = @($Devices | Sort-Object Name, Id)
    if ($ExplicitDeviceId) {
        $wanted = Format-DeviceId $ExplicitDeviceId
        $selected = $sorted | Where-Object { $_.Id -eq $wanted }
        if (-not $selected) { throw 'The requested playback device is not connected; no files changed.' }
        return $selected
    }
    if (-not $ForcePrompt) {
        if ($Configured.Managed -and $Configured.DeviceId) {
            $current = @($sorted | Where-Object { $_.Id -eq $Configured.DeviceId })
            if ($current.Count -eq 1) { return $current[0] }
        }
        $lookupName = if ($Configured.DeviceName) { $Configured.DeviceName } else { $script:DefaultHeadphoneName }
        $byName = @($sorted | Where-Object { $_.Name -eq $lookupName })
        if ($byName.Count -eq 1) { return $byName[0] }
    }
    Write-Host 'Available playback devices:' -ForegroundColor Cyan
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        $d = $sorted[$i]
        $tags = @()
        if ($Configured.DeviceId -eq $d.Id) { $tags += 'Saved' }
        if ($DefaultConsoleId -eq $d.Id) { $tags += 'Default' }
        if ($DefaultCommsId -eq $d.Id) { $tags += 'Comms' }
        $tags += $(if ($d.ApoInstalled) { 'APO:Yes' } else { 'APO:No' })
        if ($d.Channels) { $tags += "$($d.Channels)ch" }
        Write-Host ('{0}. {1} ({2}) [{3}]' -f ($i + 1), $d.Name, $d.Connector, ($tags -join ', '))
    }
    $choice = Read-Host 'Choose your HEADPHONE playback device number'
    if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $sorted.Count) { throw 'Invalid selection; no files changed.' }
    return $sorted[[int]$choice - 1]
}

function Prompt-WithDefault([string]$Label, [string]$DefaultValue) {
    $raw = Read-Host "$Label [default: $DefaultValue]"
    if ([string]::IsNullOrWhiteSpace($raw)) { return $DefaultValue }
    return $raw.Trim()
}

function Prompt-Number([string]$Label, [double]$DefaultValue, [double]$Min, [double]$Max) {
    $raw = Prompt-WithDefault $Label ([string]$DefaultValue)
    $parsed = 0.0
    if (-not [double]::TryParse($raw, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        throw "Invalid number '$raw' for $Label."
    }
    if ($parsed -lt $Min -or $parsed -gt $Max) {
        throw "$Label must be between $Min and $Max (got $parsed)."
    }
    return $parsed
}

function Invoke-TuneWizard([string]$ConfigDir, [string]$ProjectRoot, [string]$Plugin, $SelectedDevice) {
    $existing = Get-DeviceProfile $ConfigDir $SelectedDevice.Id $SelectedDevice.Name
    $settings = $null
    if ($existing) {
        Write-Host ("Found saved custom profile for $($SelectedDevice.Name) (updated: $($existing.UpdatedAt)).") -ForegroundColor Cyan
        Write-Host '1. Re-apply saved custom profile directly (no parameter changes)'
        Write-Host '2. Modify parameters starting from saved custom profile'
        Write-Host '3. Start fresh from Distance (keeps loudness distance + 3.2 kHz clarity + limiter)'
        Write-Host '4. Start fresh from QuietSteps (compresses gunshots and boosts faint footsteps)'
        $modeChoice = Read-Host 'Choose option [1-4, default: 1]'
        if ([string]::IsNullOrWhiteSpace($modeChoice) -or $modeChoice -eq '1') {
            $presetText = Build-CustomPresetText $existing $Plugin
            return Set-PubgConfiguration -Directory $ConfigDir -Mode Enable -SelectedDevice $SelectedDevice.Id -Plugin $Plugin -DeviceName $SelectedDevice.Name -PresetName 'Custom' -ChannelMode $existing.ChannelMode -PresetContent $presetText
        } elseif ($modeChoice -eq '2') {
            $settings = $existing
        } elseif ($modeChoice -eq '4') {
            $settings = Get-DefaultProfileSettings 'QuietSteps'
        } else {
            $settings = Get-DefaultProfileSettings 'Distance'
        }
    } else {
        Write-Host "Creating a personal profile for: $($SelectedDevice.Name)" -ForegroundColor Cyan
        Write-Host '1. Start from Distance (recommended: preserves distance/floor cues + peak limiter)'
        Write-Host '2. Start from QuietSteps (stronger compression: boosts faint footsteps, blurs distance)'
        $baseChoice = Read-Host 'Choose starting base [1-2, default: 1]'
        $settings = Get-DefaultProfileSettings $(if ($baseChoice -eq '2') { 'QuietSteps' } else { 'Distance' })
    }

    $hpAns = Prompt-WithDefault 'Enable low-frequency high-pass cut to reduce bomb/engine rumble? (y/n)' $(if ($settings.HighPassEnabled) { 'y' } else { 'n' })
    $hpEnabled = $hpAns -match '^(y|yes|1|true)$'
    $hpHz = if ($hpEnabled) { [int](Prompt-Number 'High-pass cutoff Hz (20-300)' $settings.HighPassHz 20 300) } else { [int]$settings.HighPassHz }

    $eqAns = Prompt-WithDefault 'Enable presence EQ peak boost for same-floor footsteps? (y/n)' $(if ($settings.EqEnabled) { 'y' } else { 'n' })
    $eqEnabled = $eqAns -match '^(y|yes|1|true)$'
    $eqHz = if ($eqEnabled) { [int](Prompt-Number 'EQ center frequency Hz (200-16000)' $settings.EqFreqHz 200 16000) } else { [int]$settings.EqFreqHz }
    $eqGain = if ($eqEnabled) { Prompt-Number 'EQ gain dB (-12 to +12)' $settings.EqGainDb -12 12 } else { [double]$settings.EqGainDb }
    $eqQ = if ($eqEnabled) { Prompt-Number 'EQ Q bandwidth (0.2 to 10)' $settings.EqQ 0.2 10 } else { [double]$settings.EqQ }

    $threshDb = Prompt-Number 'ReaComp threshold dB (-60 to 0; Distance=-6, QuietSteps=-18)' $settings.ThreshDb -60 0
    $ratio = Prompt-Number 'ReaComp ratio (1 to 100; Distance=20, QuietSteps=4)' $settings.Ratio 1 100
    $releaseMs = Prompt-Number 'ReaComp release ms (1 to 5000; Distance=50, QuietSteps=80)' $settings.ReleaseMs 1 5000
    $kneeDb = Prompt-Number 'ReaComp knee dB (0 to 24; Distance=2, QuietSteps=3)' $settings.KneeDb 0 24
    $wetDb = Prompt-Number 'ReaComp output Wet gain dB (-24 to +12; Distance=0, QuietSteps=3)' $settings.WetDb -24 12

    $defaultChan = if ($SelectedDevice.Channels -and [int]$SelectedDevice.Channels -gt 2) {
        Write-Host ("NOTE: This endpoint currently runs in $($SelectedDevice.Channels)-channel mode. 'L R' keeps stereo balance; 'all' processes surround channels independently.") -ForegroundColor Yellow
        [string]$settings.ChannelMode
    } else {
        'L R'
    }
    $chanInput = Prompt-WithDefault "Channel scope ('L R' or 'all')" $defaultChan
    $channelMode = if ($chanInput -eq 'all') { 'all' } else { 'L R' }

    $finalSettings = [ordered]@{
        Base            = [string]$settings.Base
        HighPassEnabled = $hpEnabled
        HighPassHz      = $hpHz
        EqEnabled       = $eqEnabled
        EqFreqHz        = $eqHz
        EqGainDb        = $eqGain
        EqQ             = $eqQ
        ThreshDb        = $threshDb
        Ratio           = $ratio
        ReleaseMs       = $releaseMs
        KneeDb          = $kneeDb
        WetDb           = $wetDb
        ChannelMode     = $channelMode
    }
    $presetText = Build-CustomPresetText $finalSettings $Plugin
    $savedPath = Save-DeviceProfile $ConfigDir $SelectedDevice.Id $SelectedDevice.Name $finalSettings
    Write-Host ('Saved personal profile: ' + $savedPath) -ForegroundColor Green
    return Set-PubgConfiguration -Directory $ConfigDir -Mode Enable -SelectedDevice $SelectedDevice.Id -Plugin $Plugin -DeviceName $SelectedDevice.Name -PresetName 'Custom' -ChannelMode $channelMode -PresetContent $presetText
}

# Dot-sourcing loads the same functions used by the regression checks.
if ($MyInvocation.InvocationName -eq '.') { return }
$resultCode = 0
try {
    if ($Action -ne 'Status') {
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $admin) {
            $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1}' -f $PSCommandPath, $Action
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
    $projectRoot = Split-Path $PSScriptRoot -Parent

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
    } elseif ($Action -in 'Enable', 'Select', 'Tune') {
        $plugin = Find-ReaCompPlugin $apo.InstallPath
        $devices = @(Get-PlaybackDevices)
        $configured = Get-ConfiguredDevice $configDir
        $defaultConsole = Get-DefaultPlaybackId 0
        $defaultComms = Get-DefaultPlaybackId 2
        $forcePrompt = ($Action -eq 'Select')
        $selected = Select-PlaybackDeviceInteractive -Devices $devices -Configured $configured -DefaultConsoleId $defaultConsole -DefaultCommsId $defaultComms -ExplicitDeviceId $DeviceId -ForcePrompt:$forcePrompt
        Write-Host ('Headphones: ' + $selected.Name + ' ' + $selected.Id)
        if ($configured.Managed -and $configured.DeviceId -and $configured.DeviceId -ne (Format-DeviceId $selected.Id)) {
            Write-Host ('Headphone changed: ' + $configured.DeviceId + ' -> ' + $selected.Id) -ForegroundColor Yellow
        }
        if (-not $selected.ApoInstalled) {
            Start-Process -FilePath (Join-Path $apo.InstallPath 'DeviceSelector.exe') -WorkingDirectory $apo.InstallPath -WindowStyle Normal
            throw 'Equalizer APO is not installed on this headphone yet (first use, new USB port or driver update). In Device Selector tick this HEADPHONE under Playback devices, apply it, reboot if asked, then run this script again. No preset written yet.'
        }
        if ($Action -eq 'Tune') {
            $state = Invoke-TuneWizard -ConfigDir $configDir -ProjectRoot $projectRoot -Plugin $plugin -SelectedDevice $selected
        } elseif ($Action -eq 'Select') {
            $savedCustom = Get-DeviceProfile $configDir $selected.Id $selected.Name
            Write-Host 'Choose preset for this headphone:' -ForegroundColor Cyan
            Write-Host '1. Distance (recommended: preserves distance/floor cues + peak limiter)'
            Write-Host '2. QuietSteps (compresses gunshots and boosts faint footsteps)'
            if ($savedCustom) { Write-Host '3. Custom (re-apply saved personal profile for this headphone)' }
            $pChoice = Read-Host 'Choose preset number [default: 1]'
            if ($pChoice -eq '2') {
                $template = Get-PresetTemplate $projectRoot 'QuietSteps'
                $state = Set-PubgConfiguration -Directory $configDir -Mode Enable -SelectedDevice $selected.Id -Template $template -Plugin $plugin -DeviceName $selected.Name -PresetName 'QuietSteps'
            } elseif ($pChoice -eq '3' -and $savedCustom) {
                $presetText = Build-CustomPresetText $savedCustom $plugin
                $state = Set-PubgConfiguration -Directory $configDir -Mode Enable -SelectedDevice $selected.Id -Plugin $plugin -DeviceName $selected.Name -PresetName 'Custom' -ChannelMode $savedCustom.ChannelMode -PresetContent $presetText
            } else {
                $template = Get-PresetTemplate $projectRoot 'Distance'
                $state = Set-PubgConfiguration -Directory $configDir -Mode Enable -SelectedDevice $selected.Id -Template $template -Plugin $plugin -DeviceName $selected.Name -PresetName 'Distance'
            }
        } else {
            if ($Preset -eq 'Custom') {
                $savedCustom = Get-DeviceProfile $configDir $selected.Id $selected.Name
                if (-not $savedCustom) { throw 'No saved custom profile for this headphone yet. Run Tune-PUBG.cmd first.' }
                $presetText = Build-CustomPresetText $savedCustom $plugin
                $state = Set-PubgConfiguration -Directory $configDir -Mode Enable -SelectedDevice $selected.Id -Plugin $plugin -DeviceName $selected.Name -PresetName 'Custom' -ChannelMode $savedCustom.ChannelMode -PresetContent $presetText
            } else {
                $template = Get-PresetTemplate $projectRoot $Preset
                $state = Set-PubgConfiguration -Directory $configDir -Mode Enable -SelectedDevice $selected.Id -Template $template -Plugin $plugin -DeviceName $selected.Name -PresetName $Preset
            }
        }
        Write-Host ('Preset written: ' + $state.Preset + '. It affects all sound played through this selected endpoint, including music and voice chat.')
        $null = Show-Status $configDir
        Write-Host 'Run Check-PUBG.cmd (with PUBG closed) to confirm the effect is live; this message alone does not prove it.'
        if ($state.Backup) { Write-Host ('Original config backup: ' + $state.Backup) }
    } else {
        $state = Set-PubgConfiguration -Directory $configDir -Mode $Action
        Write-Host ($Action + ' completed.')
        if ($state.Backup) { Write-Host ('Original config backup: ' + $state.Backup) }
    }
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    $resultCode = 1
}
if ($Pause) { $null = Read-Host 'Press Enter to close' }
exit $resultCode
