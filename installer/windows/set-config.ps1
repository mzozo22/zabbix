# Run by the Netwatch Agent installer, as administrator.
# Copies the settings chosen during installation into netwatch_agent2.conf.
# With -Import it first carries over the settings of an older agent, which the
# installer saved in the "previous-version" folder.
param(
    [switch]$Import,
    [string]$Dir = $PSScriptRoot,
    [string]$Key = 'HKLM:\SOFTWARE\Netwatch\Agent',
    [hashtable]$Choices            # used for testing instead of the registry
)
$ErrorActionPreference = 'Stop'
try {
    if (-not $Choices) {
        $r = Get-ItemProperty -LiteralPath $Key
        $Choices = @{ Server = $r.Server; ServerActive = $r.ServerActive; Hostname = $r.Hostname }
    }
    # Remove line breaks, so one value can never become two settings.
    $server = ("$($Choices.Server)"       -replace '[\x00-\x1f]', '').Trim()
    $active = ("$($Choices.ServerActive)" -replace '[\x00-\x1f]', '').Trim()
    $name   = ("$($Choices.Hostname)"     -replace '[\x00-\x1f]', '').Trim()

    $conf = Join-Path $Dir 'netwatch_agent2.conf'
    $defaults = Join-Path $Dir 'defaults'
    if ($Import -and (Test-Path -LiteralPath $conf)) {
        # Start from the new version's own file, and keep a copy of the one that was here.
        Copy-Item -LiteralPath $conf (Join-Path $Dir 'previous-version\netwatch_agent2.conf.replaced') -Force
        Remove-Item -LiteralPath $conf
    }
    # Make a live copy of every settings file that is not there yet.
    foreach ($f in Get-ChildItem -LiteralPath $defaults -Recurse -File) {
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

    if ($Import) {
        $prev = Join-Path $Dir 'previous-version'
        $oldPath = [IO.File]::ReadAllLines((Join-Path $prev 'old-path.txt'))[0].Trim()
        $oldDir = $oldPath.Substring(0, $oldPath.LastIndexOf('\'))
        $newD = Join-Path $Dir 'netwatch_agent2.d'

        # Old extra settings files. Files with nothing switched on are skipped, so the new
        # agent keeps its own up-to-date examples.
        $oldD = @(Get-ChildItem -LiteralPath $prev -Directory -Filter 'netwatch_agent*.d')
        foreach ($d in $oldD) {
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
        foreach ($l in [IO.File]::ReadAllLines((Join-Path $prev 'old.conf'))) {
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

        # Switch off the new file's own value for anything carried over, then add the old values.
        $keys = @('Server', 'ServerActive', 'Hostname') + @($carry | ForEach-Object { $_.Split('=')[0] })
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\s*([^#=\s][^=]*?)\s*=' -and $Matches[1] -ne 'Include' -and $keys -contains $Matches[1]) {
                $lines[$i] = '# ' + $lines[$i]
            }
        }
        $lines.Add('')
        $lines.Add('### Settings carried over from the previous Netwatch agent')
        foreach ($l in $carry) { if ($l -notlike 'Include=*' -or -not $lines.Contains($l)) { $lines.Add($l) } }
        Write-Output "Carried over $($carry.Count) settings from $oldPath"
    }

    # No separate address for active checks: use the server address, but only when the file has
    # the example value or both settings were the same until now. Leave out ranges such as
    # 10.0.0.0/8, which are not valid there.
    $was = @{}
    foreach ($l in $lines) { if ($l -match '^\s*(Server|ServerActive)\s*=\s*(.*?)\s*$') { $was[$Matches[1]] = $Matches[2] } }
    if (-not $active -and $server -and $was['ServerActive'] -and ($was['ServerActive'] -in '127.0.0.1', $was['Server'])) {
        $active = (($server -split ',').Trim() | Where-Object { $_ -and $_ -notmatch '/' }) -join ','
    }
    if ($server) { Set-Setting 'Server' $server }
    if ($active) { Set-Setting 'ServerActive' $active }

    if ($name) { Set-Setting 'Hostname' $name }
    else {
        # Without a Hostname line the agent uses the computer's own name.
        $i = $lines.IndexOf('Hostname=Windows host')
        if ($i -ge 0) { $lines[$i] = '# Hostname=Windows host' }
    }

    # Keep the log beside the program instead of in the root of C:.
    if (-not ($lines -match '^\s*LogFile\s*=')) {
        Set-Setting 'LogFile' (Join-Path $Dir 'netwatch_agent2.log')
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
        if ($code) { Write-Output 'The new agent does not accept these settings.'; exit 1 }
    }
    exit 0
} catch {
    Write-Output "Could not write the settings: $_"
    exit 1
}
