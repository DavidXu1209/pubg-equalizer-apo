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
[IO.File]::WriteAllBytes($config,$original)
$originalHash = (Get-FileHash -LiteralPath $config).Hash
$id = '{00000000-1111-2222-3333-444444444444}'
$first = Set-PubgConfiguration $testDir Enable $id $template $plugin
Assert ((Get-FileHash -LiteralPath $first.Backup).Hash -eq $originalHash) 'Original bytes were not preserved.'
Assert (([IO.File]::ReadAllText($config)).Contains('Device: ' + $id)) 'Preset is not restricted to the selected endpoint.'
Assert (([IO.File]::ReadAllText((Join-Path $testDir 'pubg-cloudiii.txt'))).Contains($plugin)) 'Installed DLL path was not substituted.'
$second = Set-PubgConfiguration $testDir Enable $id $template $plugin
Assert ($second.Backup -eq $first.Backup) 'Repeated Enable replaced the original backup.'
$null = Set-PubgConfiguration -Directory $testDir -Mode Disable
Assert (-not ([IO.File]::ReadAllText($config)).Contains('Include:')) 'Disable left the processing enabled.'
$null = Set-PubgConfiguration $testDir Enable $id $template $plugin
$null = Set-PubgConfiguration -Directory $testDir -Mode Restore
Assert ((Get-FileHash -LiteralPath $config).Hash -eq $originalHash) 'Restore changed the original bytes.'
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
$empty = Join-Path $testDir 'initially-empty'
$null = New-Item -ItemType Directory -Path $empty
$null = Set-PubgConfiguration $empty Enable $id $template $plugin
$null = Set-PubgConfiguration -Directory $empty -Mode Restore
Assert (-not (Test-Path -LiteralPath (Join-Path $empty 'config.txt'))) 'Restore did not preserve the original absence of config.txt.'
$failed = $false
try { Assert-X64Plugin $plugin } catch { $failed = $true }
Assert $failed 'Invalid DLL was accepted.'
$pe = New-Object byte[] 128
$pe[0] = 0x4D; $pe[1] = 0x5A; $pe[60] = 64
$pe[64] = 0x50; $pe[65] = 0x45; $pe[68] = 0x64; $pe[69] = 0x86
[IO.File]::WriteAllBytes($plugin,$pe)
Assert-X64Plugin $plugin
$pe[68] = 0x4C; $pe[69] = 0x01
[IO.File]::WriteAllBytes($plugin,$pe)
$failed = $false
try { Assert-X64Plugin $plugin } catch { $failed = $true }
Assert $failed '32-bit DLL was accepted.'
# Stale-device detection: the preset still points at an endpoint Windows has replaced.
$stale = Join-Path $testDir 'stale'
$null = New-Item -ItemType Directory -Path $stale
$oldId = '{0cec24ff-c1ae-4efc-adba-056a28462b24}'
$newId = '{b7b1bc5f-38b8-4feb-8da4-811069c5b3a3}'
$null = Set-PubgConfiguration $stale Enable $oldId $template $plugin
$configured = Get-ConfiguredDevice $stale
Assert ($configured.Managed -and $configured.Processing -and $configured.DeviceId -eq $oldId) 'Configured device was not read back.'
$headphone = [pscustomobject]@{Id=$newId;Name='HyperX Cloud III';Connector='Headphones';ApoInstalled=$false}
$issues = @(Get-PubgIssues $configured @($headphone) $newId)
Assert ($issues.Count -eq 1 -and $issues[0].Contains($newId)) 'A replaced headphone endpoint was not reported.'
$bound = [pscustomobject]@{Id=$oldId;Name='HyperX Cloud III';Connector='Headphones';ApoInstalled=$true}
Assert (@(Get-PubgIssues $configured @($bound) $oldId).Count -eq 0) 'A healthy setup was reported as broken.'
$unbound = [pscustomobject]@{Id=$oldId;Name='HyperX Cloud III';Connector='Headphones';ApoInstalled=$false}
Assert (@(Get-PubgIssues $configured @($unbound) $oldId)[0].Contains('not installed')) 'Missing APO binding was not reported.'
$speaker = [pscustomobject]@{Id=$newId;Name='Speakers';Connector='Speakers';ApoInstalled=$false}
Assert (@(Get-PubgIssues $configured @($bound,$speaker) $newId).Count -eq 0) 'Another default output must not block the check.'
Assert (@(Get-PubgWarnings $configured @($bound,$speaker) $newId)[0].Contains('default playback')) 'Wrong default output was not reported.'
Assert (@(Get-PubgWarnings $configured @($bound,$speaker) $oldId).Count -eq 0) 'Correct default output was reported.'
$null = Set-PubgConfiguration -Directory $stale -Mode Disable
$configured = Get-ConfiguredDevice $stale
Assert ((-not $configured.Processing) -and $configured.DeviceId -eq $oldId) 'Disabled preset lost its device or still reported processing.'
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
# Both presets: named first line, a ReaComp line, DLL path substitution, and the active name read back.
foreach ($name in 'Distance', 'QuietSteps') {
    $file = Get-PresetTemplate $projectRoot $name
    Assert (Test-Path -LiteralPath $file) "Preset $name is missing."
    $text = [IO.File]::ReadAllText($file)
    Assert $text.StartsWith("# PUBG preset: $name ") "Preset $name has no matching name line."
    Assert ($text -match '(?m)^VSTPlugin: Library "C:\\Program Files\\VSTPlugins\\ReaPlugs\\reacomp-standalone\.dll"') "Preset $name has no ReaComp line."
    $dir = Join-Path $testDir ('preset-' + $name)
    $null = New-Item -ItemType Directory -Path $dir
    $null = Set-PubgConfiguration $dir Enable $id $file $plugin
    Assert (([IO.File]::ReadAllText((Join-Path $dir 'pubg-cloudiii.txt'))).Contains($plugin)) "DLL path was not substituted in $name."
    Assert ((Get-ActivePresetName $dir) -eq $name) "Active preset name for $name was not read back."
}
$none = Join-Path $testDir 'no-profile'
$null = New-Item -ItemType Directory -Path $none
Assert ((Get-ActivePresetName $none) -eq '(none)') 'Missing profile was not reported as none.'
$distanceText = [IO.File]::ReadAllText((Get-PresetTemplate $projectRoot 'Distance'))
Assert ($distanceText -match 'Thresh 0\.50118723 Ratio 0\.19191919' -and $distanceText -match 'Wet 1 ' -and $distanceText -match '(?m)^Filter: ON PK Fc 3200 Hz Gain 3 dB Q 0\.9') 'Distance preset values changed without updating the README and tests.'
Remove-Item -LiteralPath $testDir -Recurse -Force
Write-Host 'PASS: backup, selected-device scope, DLL path, repeated enable, disable/re-enable, exact restore, missing dependency, manual edit protection, originally absent config, DLL architecture, stale headphone ID, missing APO binding, default output warning, trace parsing, both presets.'
