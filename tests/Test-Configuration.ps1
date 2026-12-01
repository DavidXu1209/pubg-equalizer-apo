$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Manage-PUBG.ps1')
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }

$testDir = Join-Path ([IO.Path]::GetTempPath()) ('pubg-apo-test-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testDir
$projectRoot = Split-Path $PSScriptRoot -Parent
$template = Get-PresetTemplate $projectRoot 'Distance'
$plugin = Join-Path $testDir 'test-plugin.dll'
Write-Utf8File $plugin 'Test placeholder. Never loaded or executed.'
$config = Join-Path $testDir 'config.txt'
$original = [byte[]](239,187,191,35,32,111,114,105,103,105,110,97,108,13,10,80,114,101,97,109,112,58,32,45,54,32,100,66,13,10)
[IO.File]::WriteAllBytes($config, $original)
$originalHash = (Get-FileHash -LiteralPath $config).Hash
$id = '{00000000-1111-2222-3333-444444444444}'

# Basic enable, device restriction, DLL substitution, repeated enable, disable, and exact restore.
$first = Set-PubgConfiguration $testDir Enable $id $template $plugin -DeviceName 'HyperX Cloud III' -PresetName 'Distance'
Assert ((Get-FileHash -LiteralPath $first.Backup).Hash -eq $originalHash) 'Original bytes were not preserved.'
Assert (([IO.File]::ReadAllText($config)).Contains('Device: ' + $id)) 'Preset is not restricted to the selected endpoint.'
Assert (([IO.File]::ReadAllText((Join-Path $testDir 'pubg-cloudiii.txt'))).Contains($plugin)) 'Installed DLL path was not substituted.'
$second = Set-PubgConfiguration $testDir Enable $id $template $plugin -DeviceName 'HyperX Cloud III' -PresetName 'Distance'
Assert ($second.Backup -eq $first.Backup) 'Repeated Enable replaced the original backup.'
$null = Set-PubgConfiguration -Directory $testDir -Mode Disable
Assert (-not ([IO.File]::ReadAllText($config)).Contains('Include:')) 'Disable left the processing enabled.'
$null = Set-PubgConfiguration $testDir Enable $id $template $plugin -DeviceName 'HyperX Cloud III' -PresetName 'Distance'
$null = Set-PubgConfiguration -Directory $testDir -Mode Restore
Assert ((Get-FileHash -LiteralPath $config).Hash -eq $originalHash) 'Restore changed the original bytes.'

# Missing DLL and manual edit protection.
$failed = $false
try { $null = Set-PubgConfiguration $testDir Enable $id $template (Join-Path $testDir 'missing.dll') } catch { $failed = $true }
Assert $failed 'Missing DLL was accepted.'
Assert ((Get-FileHash -LiteralPath $config).Hash -eq $originalHash) 'Missing DLL changed the original config.'
$null = Set-PubgConfiguration $testDir Enable $id $template $plugin
Write-Utf8File $config '# Manually edited after enable'
$failed = $false
try { $null = Set-PubgConfiguration $testDir Enable $id $template $plugin } catch { $failed = $true }
Assert $failed 'Unexpected manual edits were overwritten.'
Assert (([IO.File]::ReadAllText($config)) -eq '# Manually edited after enable') 'The manual edit was not preserved.'

# Originally absent config.txt stays absent after restore.
$empty = Join-Path $testDir 'initially-empty'
$null = New-Item -ItemType Directory -Path $empty
$null = Set-PubgConfiguration $empty Enable $id $template $plugin
$null = Set-PubgConfiguration -Directory $empty -Mode Restore
Assert (-not (Test-Path -LiteralPath (Join-Path $empty 'config.txt'))) 'Restore did not preserve the original absence of config.txt.'

# PE architecture check (x64 accepted, x86 rejected).
$failed = $false
try { Assert-X64Plugin $plugin } catch { $failed = $true }
Assert $failed 'Invalid DLL was accepted.'
$pe = New-Object byte[] 128
$pe[0] = 0x4D; $pe[1] = 0x5A; $pe[60] = 64
$pe[64] = 0x50; $pe[65] = 0x45; $pe[68] = 0x64; $pe[69] = 0x86
[IO.File]::WriteAllBytes($plugin, $pe)
Assert-X64Plugin $plugin
$pe[68] = 0x4C; $pe[69] = 0x01
[IO.File]::WriteAllBytes($plugin, $pe)
$failed = $false
try { Assert-X64Plugin $plugin } catch { $failed = $true }
Assert $failed '32-bit DLL was accepted.'

# Stale-device detection for custom non-HyperX headphones, comms mismatch, multi-channel, and enhancer warnings.
$stale = Join-Path $testDir 'stale'
$null = New-Item -ItemType Directory -Path $stale
$oldId = '{0cec24ff-c1ae-4efc-adba-056a28462b24}'
$newId = '{b7b1bc5f-38b8-4feb-8da4-811069c5b3a3}'
$customName = 'My Custom USB Headset'
$null = Set-PubgConfiguration $stale Enable $oldId $template $plugin -DeviceName $customName -PresetName 'Distance'
$configured = Get-ConfiguredDevice $stale
Assert ($configured.Managed -and $configured.Processing -and $configured.DeviceId -eq $oldId -and $configured.DeviceName -eq $customName) 'Configured device name or ID was not read back.'
$headphone = [pscustomobject]@{Id=$newId;Name=$customName;Connector='Headphones';ApoInstalled=$false;Channels=2;SampleRate=48000}
$issues = @(Get-PubgIssues $configured @($headphone) $newId)
Assert ($issues.Count -eq 1 -and $issues[0].Contains($newId) -and $issues[0].Contains($customName)) 'A replaced custom headphone endpoint was not reported with its saved name.'
$bound = [pscustomobject]@{Id=$oldId;Name=$customName;Connector='Headphones';ApoInstalled=$true;Channels=2;SampleRate=48000}
Assert (@(Get-PubgIssues $configured @($bound) $oldId).Count -eq 0) 'A healthy setup was reported as broken.'
$unbound = [pscustomobject]@{Id=$oldId;Name=$customName;Connector='Headphones';ApoInstalled=$false;Channels=2;SampleRate=48000}
Assert (@(Get-PubgIssues $configured @($unbound) $oldId)[0].Contains('not installed')) 'Missing APO binding was not reported.'
$speaker = [pscustomobject]@{Id=$newId;Name='Speakers';Connector='Speakers';ApoInstalled=$false;Channels=2;SampleRate=48000}
Assert (@(Get-PubgIssues $configured @($bound, $speaker) $newId).Count -eq 0) 'Another default output must not block the check.'
Assert (@(Get-PubgWarnings $configured @($bound, $speaker) $newId).Count -eq 1) 'Wrong default output was not reported.'
Assert (@(Get-PubgWarnings $configured @($bound, $speaker) $oldId $newId)[0].Contains('communications')) 'Wrong default communications device was not reported.'
Assert (@(Get-PubgWarnings $configured @($bound, $speaker) $oldId $oldId).Count -eq 0) 'Correct default outputs were reported.'

# Multi-channel endpoint warning on L R vs suppression on all channels, plus running enhancer & virtual endpoint alerts.
$surround = [pscustomobject]@{Id=$oldId;Name=$customName;Connector='Headphones';ApoInstalled=$true;Channels=8;SampleRate=48000}
$virtual = [pscustomobject]@{Id='{11111111-2222-3333-4444-555555555555}';Name='SteelSeries Sonar - Gaming';Connector='Virtual';ApoInstalled=$false;Channels=2;SampleRate=48000}
$diagMulti = Get-EnvironmentDiagnostics -Configured $configured -Devices @($surround, $virtual) -DefaultConsoleId $oldId -DefaultCommsId $oldId -RunningServices @('NahimicService','Audiosrv')
Assert (($diagMulti.Warnings -join "`n").Contains('8-channel mode')) 'Multi-channel L R warning was not emitted.'
Assert (($diagMulti.Warnings -join "`n").Contains('Nahimic')) 'Running Nahimic service conflict was not emitted.'
Assert (($diagMulti.Warnings -join "`n").Contains('SteelSeries Sonar')) 'Active virtual endpoint warning was not emitted.'
$allChanCfg = [pscustomobject]@{Managed=$true;Processing=$true;DeviceId=$oldId;DeviceName=$customName;Preset='Custom';ChannelMode='all'}
$diagAll = Get-EnvironmentDiagnostics -Configured $allChanCfg -Devices @($surround) -DefaultConsoleId $oldId -DefaultCommsId $oldId -RunningServices @()
Assert ($diagAll.Warnings.Count -eq 0) 'all-channel configuration should not trigger L R channel mismatch warning.'

$null = Set-PubgConfiguration -Directory $stale -Mode Disable
$configured = Get-ConfiguredDevice $stale
Assert ((-not $configured.Processing) -and $configured.DeviceId -eq $oldId -and $configured.Preset -eq 'Distance') 'Disabled preset lost its device or preset name.'

# Disabled Custom preset should guide the user to Tune-PUBG.cmd.
$customDir = Join-Path $testDir 'custom-state'
$null = New-Item -ItemType Directory -Path $customDir
$null = Set-PubgConfiguration $customDir Enable $oldId $template $plugin -DeviceName $customName -PresetName 'Custom' -ChannelMode 'all' -PresetContent (Build-CustomPresetText (Get-DefaultProfileSettings 'Distance') $plugin)
Assert (([IO.File]::ReadAllText((Join-Path $customDir 'config.txt'))).Contains('Channel: all')) 'Channel: all was not written to config.txt.'
$null = Set-PubgConfiguration -Directory $customDir -Mode Disable
$customDisabledIssues = @(Get-PubgIssues (Get-ConfiguredDevice $customDir) @($bound) $oldId)
Assert ($customDisabledIssues[0].Contains('Tune-PUBG.cmd')) 'Disabled Custom preset did not hint Tune-PUBG.cmd.'

# v1 state compatibility check (no DeviceName/Preset/ChannelMode keys).
$v1Dir = Join-Path $testDir 'v1-compat'
$null = New-Item -ItemType Directory -Path $v1Dir
Write-Utf8File (Join-Path $v1Dir '.pubg-apo-state.json') (@{Version=1;Active=$true;OriginalExisted=$false;Backup='b.txt';DeviceId=$oldId} | ConvertTo-Json)
Write-Utf8File (Join-Path $v1Dir 'config.txt') "$script:Marker`r`nDevice: $oldId`r`nChannel: L R`r`nInclude: pubg-cloudiii.txt`r`n"
Write-Utf8File (Join-Path $v1Dir 'pubg-cloudiii.txt') "# PUBG preset: QuietSteps`r`n"
$v1Cfg = Get-ConfiguredDevice $v1Dir
Assert ($v1Cfg.Managed -and $v1Cfg.Processing -and $v1Cfg.Preset -eq 'QuietSteps' -and $v1Cfg.ChannelMode -eq 'L R') 'Legacy v1 state was not read back compatibly.'

# Automatic selection matches saved DeviceName after a USB port change (new GUID).
$replugged = Select-PlaybackDeviceInteractive -Devices @($speaker, $headphone) -Configured ([pscustomobject]@{Managed=$true;DeviceId=$oldId;DeviceName=$customName})
Assert ($replugged.Id -eq $newId -and $replugged.Name -eq $customName) 'Saved device name did not re-match the replugged headphone.'

# ReaComp parameter conversion & custom profile generation + per-device save/load (with name fallback).
$distParams = ConvertTo-ReaCompParams (Get-DefaultProfileSettings 'Distance')
Assert ($distParams.Thresh -eq '0.50118723' -and $distParams.Ratio -eq '0.19191919' -and $distParams.Release -eq '0.01' -and $distParams.Knee -eq '0.08333333' -and $distParams.Wet -eq '1') 'Distance parameter conversion mismatch.'
$quietParams = ConvertTo-ReaCompParams (Get-DefaultProfileSettings 'QuietSteps')
Assert ($quietParams.Thresh -eq '0.12589254' -and $quietParams.Ratio -eq '0.03030303' -and $quietParams.Release -eq '0.016' -and $quietParams.Knee -eq '0.125' -and $quietParams.Wet -eq '1.41253754') 'QuietSteps parameter conversion mismatch.'
$badParam = Get-DefaultProfileSettings 'Distance'
$badParam.ThreshDb = 5
$failed = $false
try { $null = ConvertTo-ReaCompParams $badParam } catch { $failed = $true }
Assert $failed 'Out-of-range threshold was accepted.'

$customSettings = [ordered]@{
    Base = 'Distance'; HighPassEnabled = $true; HighPassHz = 80
    EqEnabled = $true; EqFreqHz = 2800; EqGainDb = 2.5; EqQ = 1.2
    ThreshDb = -9; Ratio = 12; ReleaseMs = 60; KneeDb = 2; WetDb = 0; ChannelMode = 'all'
}
$customText = Build-CustomPresetText $customSettings $plugin
Assert ($customText.StartsWith('# PUBG preset: Custom ')) 'Custom preset header missing.'
Assert ($customText -match '(?m)^Filter: ON HP Fc 80 Hz\r?$') 'High-pass filter line missing.'
Assert ($customText -match '(?m)^Filter: ON PK Fc 2800 Hz Gain 2\.5 dB Q 1\.2\r?$') 'Custom EQ line missing.'
Assert ($customText.Contains($plugin)) 'Custom preset DLL path missing.'
$null = Save-DeviceProfile $testDir $oldId $customName $customSettings
$loadedExact = Get-DeviceProfile $testDir $oldId $customName
Assert ($loadedExact.HighPassHz -eq 80 -and $loadedExact.EqFreqHz -eq 2800 -and $loadedExact.ChannelMode -eq 'all') 'Exact GUID profile lookup failed.'
$loadedByName = Get-DeviceProfile $testDir $newId $customName
Assert ($loadedByName -and $loadedByName.ThreshDb -eq -9 -and $loadedByName.DeviceName -eq $customName) 'DeviceName fallback profile lookup after GUID change failed.'

# Trace log parsing, using lines from a real Equalizer APO 1.4.2 trace.
$trace = @'
2026-10-16 12:01:40.106 11924 A1191510 (DeviceFilterFactory.cpp:59): (TRACE) Matching pattern "{0cec24ff-c1ae-4efc-adba-056a28462b24}" with device "?? HyperX Cloud III {0CEC24FF-C1AE-4EFC-ADBA-056A28462B24}"
2026-10-16 12:01:40.107 11924 A11BB080 (AbstractLibrary.cpp:75): (TRACE) Loaded library C:\Program Files\VSTPlugins\ReaPlugs\reacomp-standalone.dll
'@
$summary = Get-TraceSummary $trace $oldId
Assert ($summary.DeviceMatched -and $summary.PluginLoaded -and $summary.Errors.Count -eq 0) 'A good trace was not recognised.'
$summary = Get-TraceSummary $trace $newId
Assert (-not $summary.DeviceMatched) 'A trace for another endpoint was accepted.'
$summary = Get-TraceSummary ($trace + "`r`n2026-10-16 12:01:41.000 1 2 (VSTPluginLibrary.cpp:1): (ERROR) Could not load library") $oldId
Assert ($summary.Errors.Count -eq 1) 'APO errors were not reported.'

# Both built-in presets: named first line, ReaComp line, case-insensitive DLL path substitution, and active name read back.
foreach ($name in 'Distance', 'QuietSteps') {
    $file = Get-PresetTemplate $projectRoot $name
    Assert (Test-Path -LiteralPath $file) "Preset $name is missing."
    $text = [IO.File]::ReadAllText($file)
    Assert $text.StartsWith("# PUBG preset: $name ") "Preset $name has no matching name line."
    Assert ($text -match '(?m)^VSTPlugin: Library "C:\\Program Files\\VSTPlugins\\ReaPlugs\\reacomp-standalone\.dll"') "Preset $name has no ReaComp line."
    $dir = Join-Path $testDir ('preset-' + $name)
    $null = New-Item -ItemType Directory -Path $dir
    $null = Set-PubgConfiguration $dir Enable $id $file $plugin -DeviceName 'Test' -PresetName $name
    Assert (([IO.File]::ReadAllText((Join-Path $dir 'pubg-cloudiii.txt'))).Contains($plugin)) "DLL path was not substituted in $name."
    Assert ((Get-ActivePresetName $dir) -eq $name) "Active preset name for $name was not read back."
}
$none = Join-Path $testDir 'no-profile'
$null = New-Item -ItemType Directory -Path $none
Assert ((Get-ActivePresetName $none) -eq '(none)') 'Missing profile was not reported as none.'
$distanceText = [IO.File]::ReadAllText((Get-PresetTemplate $projectRoot 'Distance'))
Assert ($distanceText -match 'Thresh 0\.50118723 Ratio 0\.19191919' -and $distanceText -match 'Wet 1 ' -and $distanceText -match '(?m)^Filter: ON PK Fc 3200 Hz Gain 3 dB Q 0\.9') 'Distance preset values changed without updating the README and tests.'

Remove-Item -LiteralPath $testDir -Recurse -Force
Write-Host 'PASS: backup, selected-device scope, DLL path, repeated enable, disable/re-enable, exact restore, missing dependency, manual edit protection, originally absent config, DLL architecture, stale custom headphone ID, missing APO binding, console/comms output warnings, multi-channel and enhancer conflict diagnostics, v1/v2 state compatibility, ReaComp conversion, per-device profile persistence, trace parsing, all presets.'
