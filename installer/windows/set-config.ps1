# Run by the Netwatch Agent installer, as administrator.
# Copies the settings chosen during installation into netwatch_agent2.conf.
param(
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
    $lines = [Collections.Generic.List[string]][IO.File]::ReadAllLines($conf)

    # Change "Name=..." if it is there, or add it below its "# Name=" example.
    function Set-Setting([string]$Name, [string]$Value) {
        $i = $lines.FindIndex([Predicate[string]]{ param($l) $l -match "^\s*$Name\s*=" })
        if ($i -ge 0) { $lines[$i] = "$Name=$Value"; return }
        $i = $lines.FindLastIndex([Predicate[string]]{ param($l) $l -match "^#\s*$Name\s*=" })
        if ($i -ge 0) { $lines.Insert($i + 1, "$Name=$Value") } else { $lines.Add("$Name=$Value") }
    }

    # No separate address for active checks: use the server address, but only on a new
    # settings file, and leave out ranges such as 10.0.0.0/8, which are not valid there.
    if (-not $active -and $server -and $lines.Contains('ServerActive=127.0.0.1')) {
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
    exit 0
} catch {
    Write-Output "Could not write the settings: $_"
    exit 1
}
