#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
  Installs or updates the Netwatch Agent 8.0.1 (64-bit Windows).

  Update a computer that already has an agent (keeps its settings):
      .\Install-NetwatchAgent.ps1
  New computer (asks for the address if -Server is left out):
      .\Install-NetwatchAgent.ps1 -Server <address of the proxy, or of the server if there is no proxy>

  An older agent is replaced by the installer itself. Do not remove it first.
#>
param(
    [string]$Server,      # leave out on an update, to keep the address in use
    [string]$Hostname,    # leave out to keep the name in use, or on a new computer to use its full name
    [string]$Msi,         # an MSI file to use instead of downloading
    [string]$Url = 'https://download.netwatch.ai/agent/latest/netwatch_agent-8.0.1_x64.msi',
    [string]$Sha256       # if given, the MSI must have this fingerprint
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$version = '8.0.1'
$logDir = 'C:\Temp'
$work = $null
$ok = $false

function Say([string]$Text) { Write-Host "$(Get-Date -Format 'MM/dd/yyyy HH:mm:ss') $Text" }

function Show-Logo {
    Write-Host @'

                  ####
               ###########
           ########  #########
       ########          #########
    #######       #####      ########
    ####      #############     #####
    ####   #######    #######    ####
    ####   ####          ####    ####
    ####   ####          ####    ####
    ####   ####          ####    ####
    ####   ########   #######    ####
    ####     ##############     #####
    #######      ######      ########
       ########          #########
           ########  #########
               ###########
                  ####

            N E T W A T C H
'@ -ForegroundColor Blue
}

# The settings file that the installed agent uses, or nothing if there is no agent.
function Get-AgentConf {
    $svc = Get-CimInstance Win32_Service -Filter "Name='Netwatch Agent'"
    if ($svc -and $svc.PathName -match '^.*\s"?(\w:\\.+\.conf)' -and (Test-Path -LiteralPath $Matches[1])) { $Matches[1] }
}
function Get-Setting([string]$File, [string]$Name) {
    $m = Select-String -LiteralPath $File -Pattern "^\s*$Name\s*=\s*(.*?)\s*$" | Select-Object -Last 1
    if ($m) { $m.Matches[0].Groups[1].Value }
}

$null = New-Item -ItemType Directory -Force $logDir
Start-Transcript -Path "$logDir\netwatchinstaller.log" | Out-Null
try {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'This agent needs 64-bit Windows.' }

    $props = @()
    $oldConf = Get-AgentConf
    if ($oldConf) {
        Say "Found an agent that reports to $(Get-Setting $oldConf 'ServerActive'). Its settings will be kept."
    } else {
        Say 'No Netwatch Agent on this computer yet.'
        if (-not $Server) { $Server = Read-Host 'Address of your Netwatch proxy (or of the server, if you have no proxy)' }
        if (-not $Server) { throw 'A new computer needs an address. Use -Server.' }
        if (-not $Hostname) { $Hostname = [Net.Dns]::GetHostEntry('').HostName.ToLower() }
    }
    if ($Server) {
        if ($Server -notmatch '^[A-Za-z0-9._:\[\]-]+$') { throw "'$Server' is not a single address." }
        $props += "SERVER=$Server", "SERVERACTIVE=$Server"
    }
    if ($Hostname) {
        if ($Hostname -notmatch '^[A-Za-z0-9._ -]+$') { throw "'$Hostname' is not a valid host name." }
        $props += "HOSTNAME=`"$Hostname`""
    }

    # The MSI: given, next to this script, or downloaded to a folder that only administrators can change.
    if (-not $Msi) {
        $near = Join-Path $PSScriptRoot "Netwatch_agent-$version-x64.msi"
        if (Test-Path -LiteralPath $near) { $Msi = $near }
    }
    if (-not $Msi) {
        $work = Join-Path $env:SystemRoot "Temp\NetwatchAgent-$([guid]::NewGuid())"
        $null = New-Item -ItemType Directory $work
        $Msi = Join-Path $work "Netwatch_agent-$version-x64.msi"
        Say "Downloading $Url"
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Msi
    }
    $Msi = (Resolve-Path -LiteralPath $Msi).ProviderPath
    if ($Sha256 -and (Get-FileHash -LiteralPath $Msi -Algorithm SHA256).Hash -ne $Sha256) { throw 'The MSI is not the expected file.' }

    Say "Installing $Msi"
    $msiLog = "$logDir\netwatch-msi.log"
    $p = Start-Process msiexec.exe -Wait -PassThru -ArgumentList (@('/i', "`"$Msi`"", '/qn', '/norestart', '/l*v', "`"$msiLog`"") + $props)
    Say "Installer exit code $($p.ExitCode)"
    if ($p.ExitCode -notin 0, 3010) { throw "The installation failed. The reason is in $msiLog" }

    # Check the result instead of trusting the exit code.
    $conf = Get-AgentConf
    if (-not $conf) { throw 'The Netwatch Agent service was not found after the installation.' }
    $exe = Join-Path (Split-Path $conf) 'Netwatch_agent.exe'
    $have = if (Test-Path -LiteralPath $exe) { (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion }
    if ("$have" -notlike "$version*") { throw "Expected version $version, but found '$have'." }
    Start-Sleep 10
    if ((Get-Service 'Netwatch Agent').Status -ne 'Running') { throw 'The Netwatch Agent service is not running.' }

    $target = Get-Setting $conf 'ServerActive'
    $first = ($target -split '[,;]')[0].Trim()
    if ($first -match '^([A-Za-z0-9._-]+)(?::(\d+))?$') {
        $port = if ($Matches[2]) { [int]$Matches[2] } else { 10051 }
        if (-not (Test-NetConnection $Matches[1] -Port $port -WarningAction SilentlyContinue).TcpTestSucceeded) {
            Write-Warning "The agent runs, but this computer cannot reach $($Matches[1]) on port $port."
        }
    }
    $agentLog = Get-Setting $conf 'LogFile'
    if ($agentLog -and (Test-Path -LiteralPath $agentLog)) {
        $new = @(Get-Content -LiteralPath $agentLog -Tail 200)
        $start = 0
        for ($i = 0; $i -lt $new.Count; $i++) { if ($new[$i] -match 'Starting Netwatch') { $start = $i } }
        $bad = $new[$start..$new.Count] -match 'no active checks on server' | Select-Object -Last 1
        if ($bad) { Write-Warning "The agent runs, but the server or proxy does not accept this computer yet: $bad" }
    }

    Show-Logo
    $name = Get-Setting $conf 'Hostname'
    if (-not $name) { $name = $env:COMPUTERNAME }
    Write-Host ''
    Write-Host "Version:    $version"
    Write-Host "Host name:  $name"
    Write-Host "Reports to: $target"
    Write-Host 'SUCCESS: Netwatch Agent installed and running.' -ForegroundColor Green
    $ok = $true
} catch {
    Write-Host "FAILED: $_" -ForegroundColor Red
} finally {
    if ($work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    Stop-Transcript | Out-Null
}
if (-not $ok) { exit 1 }
