# Run by the Netwatch Agent installer, as administrator.
# Copies the settings chosen during installation into netwatch_agent2.conf.
# With -Import it first carries over the settings of an older agent, which the
# installer saved in the "previous-version" folder.
param(
    [switch]$Import,
    [string]$Dir = (Split-Path $PSScriptRoot),   # this script is in "defaults"
    [string]$Key = 'HKLM:\SOFTWARE\Netwatch\Agent',
    [hashtable]$Choices            # used for testing instead of the registry
)
$ErrorActionPreference = 'Stop'
$conf = Join-Path $Dir 'netwatch_agent2.conf'
$before = if (Test-Path -LiteralPath $conf) { [IO.File]::ReadAllBytes($conf) }
# After a failure, put the settings file back the way it was.
function Undo { if ($before) { [IO.File]::WriteAllBytes($conf, $before) } elseif (Test-Path -LiteralPath $conf) { Remove-Item -LiteralPath $conf } }
try {
    if (-not $Choices) {
        $r = Get-ItemProperty -LiteralPath $Key
        $Choices = @{}
        foreach ($p in $r.PSObject.Properties) { $Choices[$p.Name] = $p.Value }
    }
    # Remove line breaks, so one value can never become two settings.
    $server = ("$($Choices.Server)"       -replace '[\x00-\x1f]', '').Trim()
    $active = ("$($Choices.ServerActive)" -replace '[\x00-\x1f]', '').Trim()
    $name   = ("$($Choices.Hostname)"     -replace '[\x00-\x1f]', '').Trim()
    $meta   = ("$($Choices.HostMetadata)" -replace '[\x00-\x1f]', '').Trim()

    $defaults = Join-Path $Dir 'defaults'
    $prev = Join-Path $Dir 'previous-version'
    $oldFile = $null
    if ($Import) {
        # Settings of an older agent, saved by the installer.
        $oldFile = Join-Path $prev 'old.conf'
        $oldPath = [IO.File]::ReadAllLines((Join-Path $prev 'old-path.txt'))[0].Trim()
        $oldD = @(Get-ChildItem -LiteralPath $prev -Directory -Filter 'netwatch_agent*.d')
    } elseif ((Test-Path -LiteralPath $conf) -and -not (Select-String -LiteralPath $conf -Pattern '^# Layout version: 8\.0' -Quiet)) {
        # An early 8.0.1 settings file: move its settings into the current layout.
        $oldFile = Join-Path $prev 'netwatch_agent2.conf.old-layout'
        $oldPath = $conf
        $oldD = @(Get-ChildItem -LiteralPath $Dir -Directory -Filter 'netwatch_agent*.d')
        $null = New-Item -ItemType Directory -Force $prev
        Copy-Item -LiteralPath $conf $oldFile -Force
    }
    if ($oldFile -and (Test-Path -LiteralPath $conf)) {
        # Start from the new version's own file, and keep a copy of the one that was here.
        Copy-Item -LiteralPath $conf (Join-Path $prev 'netwatch_agent2.conf.replaced') -Force
        Remove-Item -LiteralPath $conf
    }
    # Make a live copy of every settings file that is not there yet.
    foreach ($f in Get-ChildItem -LiteralPath $defaults -Recurse -File) {
        if ($f.Extension -ne '.conf') { continue }
        $to = Join-Path $Dir $f.FullName.Substring($defaults.Length + 1)
        if (Test-Path -LiteralPath $to) { continue }
        $null = New-Item -ItemType Directory -Force (Split-Path $to)
        Copy-Item -LiteralPath $f.FullName $to
    }
    $lines = [Collections.Generic.List[string]][IO.File]::ReadAllLines($conf)

    # Change "Name=..." if it is there, or add it below its "# Name=" example.
    function Set-Setting([string]$Name, [string]$Value) {
        $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -match "^\s*$Name\s*=" })
        if ($i -ge 0) { $lines[$i] = "$Name=$Value"; return }
        $i = $lines.FindLastIndex([Predicate[string]]{ param($l) $l -match "^#\s*$Name\s*=" })
        if ($i -ge 0) { $lines.Insert($i + 1, "$Name=$Value") } else { $lines.Add("$Name=$Value") }
    }

    if ($oldFile) {
        $oldDir = $oldPath -replace '[\\/][^\\/]+$', ''
        $newD = Join-Path $Dir 'netwatch_agent2.d'

        # Old extra settings files. Files with nothing switched on are skipped, so the new
        # agent keeps its own up-to-date examples.
        foreach ($d in $oldD) {
            if ($d.FullName -eq $newD) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $d.FullName -Recurse -File) {
                if (-not (Select-String -LiteralPath $f.FullName -Pattern '^\s*[^#\s]' -Quiet)) { continue }
                $to = Join-Path $newD $f.FullName.Substring($d.FullName.Length + 1)
                $null = New-Item -ItemType Directory -Force (Split-Path $to)
                Copy-Item -LiteralPath $f.FullName $to -Force
                Write-Output "Carried over $($f.Name)"
            }
        }

        # Collect every setting that is switched on in the old file, in its original order.
        $carry = [Collections.Generic.List[string]]::new()
        foreach ($l in [IO.File]::ReadAllLines($oldFile)) {
            if ($l -notmatch '^\s*([^#=\s][^=]*?)\s*=\s*(.*?)\s*$') { continue }
            $k = $Matches[1]; $v = $Matches[2]
            if ($k -eq 'LogFile' -and $v -match '\\netwatch_agentd?\.log$') { continue }   # new log, new name
            if ($k -eq 'Include') {
                if ($v -match '^\.[\\/]') { $v = "$oldDir\" + $v.Substring(2) }
                foreach ($d in $oldD) {
                    $was = "$oldDir\$($d.Name)\"
                    if ("$v\".StartsWith($was, 'OrdinalIgnoreCase')) {
                        $v = '.\netwatch_agent2.d\' + "$v\".Substring($was.Length).TrimEnd('\')
                    }
                }
                # The new settings file already has this one.
                if ($v -eq '.\netwatch_agent2.d\plugins.d\*.conf') { continue }
            }
            $carry.Add("$k=$v")
        }

        # These may appear more than once. For any other setting the agent uses one value, the last.
        $many = '^(UserParameter|Alias|PerfCounter|PerfCounterEn|Include|Plugins\..*|(Allow|Deny)Key(Regexp)?)$'
        $groups = [ordered]@{}
        foreach ($l in $carry) {
            $k = $l.Split('=')[0]
            $g = if ($k -match '^(Allow|Deny)Key') { 'DenyKey' } else { $k }   # their order matters, keep them together
            if (-not $groups.Contains($g) -or $k -notmatch $many) { $groups[$g] = @() }
            if ($groups[$g] -notcontains $l) { $groups[$g] += $l }
        }

        # Switch off example values that the old file did not have.
        foreach ($k in 'Server', 'ServerActive', 'Hostname', 'HostMetadata') {
            $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -match "^$k=" })
            if (-not $groups.Contains($k) -and $i -ge 0) { $lines[$i] = '# ' + $lines[$i] }
        }

        # Put every old setting in its own place in the new file, or at the end if it has none.
        $rest = @()
        foreach ($g in $groups.Keys) {
            $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -match "^$g=" })
            if ($i -lt 0) { $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -match "^# $g=" }) }
            if ($i -lt 0) { $rest += $groups[$g]; continue }
            if ($g -eq 'Include') { $i++ } else { $lines.RemoveAt($i) }
            $lines.InsertRange($i, [string[]]$groups[$g])
        }
        if ($rest) {
            $lines.AddRange([string[]](@('', '####### OTHER SETTINGS KEPT FROM THE PREVIOUS AGENT #######') + $rest))
        }
        Write-Output "Carried over $($carry.Count) settings from $oldPath"
    }

    # No separate address for active checks: use the server address, but only when the file has
    # the example value or both settings were the same until now. Leave out ranges such as
    # 10.0.0.0/8, which are not valid there.
    $was = @{}
    foreach ($l in $lines) { if ($l -match '^\s*(Server|ServerActive)\s*=\s*(.*?)\s*$') { $was[$Matches[1]] = $Matches[2] } }
    if (-not $Choices.FromScreen -and -not $active -and $server -and $was['ServerActive'] -and ($was['ServerActive'] -in '127.0.0.1', $was['Server'])) {
        $active = (($server -split ',').Trim() | Where-Object { $_ -and $_ -notmatch '/' }) -join ','
    }
    if ($server) { Set-Setting 'Server' $server }
    # The settings screen says that an empty address switches active checks off.
    if ($active -or $Choices.FromScreen) { Set-Setting 'ServerActive' $active }
    if ($meta) { Set-Setting 'HostMetadata' $meta }
    foreach ($k in 'ListenPort', 'TLSConnect', 'TLSAccept', 'TLSPSKIdentity', 'TLSPSKFile', 'TLSCAFile', 'TLSCertFile', 'TLSKeyFile') {
        $v = ("$($Choices.$k)" -replace '[\x00-\x1f]', '').Trim()
        if ($v) { Set-Setting $k $v }
    }

    if ($name) { Set-Setting 'Hostname' $name }
    else {
        # Without a Hostname line the agent uses the computer's own name.
        $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -eq 'Hostname=Windows host' -or ($Choices.FromScreen -and $l -match '^\s*Hostname\s*=') })
        if ($i -ge 0) { $lines[$i] = '# Hostname=Windows host' }
    }

    # Use this computer's own data folder, and make sure the log folder exists. Only the system
    # and administrators may write to it, because the agent runs with full rights.
    if ($env:ProgramData) {
        $data = Join-Path $env:ProgramData 'Netwatch Agent'
        for ($i = 0; $i -lt $lines.Count; $i++) { $lines[$i] = $lines[$i].Replace('C:\ProgramData\Netwatch Agent', $data) }
        if ($lines -match ('^LogFile=' + [regex]::Escape("$data\"))) {
            $null = New-Item -ItemType Directory -Force (Join-Path $data 'Logs')
            $ErrorActionPreference = 'Continue'
            $null = & icacls.exe $data /setowner '*S-1-5-32-544' /T /C /Q 2>&1
            $null = & icacls.exe $data /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q 2>&1
            $ErrorActionPreference = 'Stop'
        }
    }

    [IO.File]::WriteAllLines($conf, $lines, (New-Object Text.UTF8Encoding $false))
    Write-Output "Settings written to $conf"

    # Let the agent itself check the file. A mistake stops the installation here, with the reason in its log.
    $exe = Join-Path $Dir 'Netwatch_agent.exe'
    if (Test-Path -LiteralPath $exe) {
        $ErrorActionPreference = 'Continue'
        $check = & $exe -c $conf -T 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
        $check | Write-Output
        if ($code) { Write-Output 'The new agent does not accept these settings.'; Undo; exit 1 }
    }
    exit 0
} catch {
    Write-Output "Could not write the settings: $_"
    Undo
    exit 1
}
