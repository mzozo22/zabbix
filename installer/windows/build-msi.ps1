# Builds the Netwatch Agent MSI from the compiled agent.
#   powershell -ExecutionPolicy Bypass -File build-msi.ps1
param(
    [string]$Version  = '8.0.1',
    [string]$AgentDir = "C:\netwatch\Netwatch_agent-$Version",
    [string]$WixDir   = 'C:\netwatch\wix314',
    [string]$OutDir   = 'C:\netwatch\msi'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

Write-Host '1. Checking the compiled agent'
$exe = Join-Path $AgentDir 'sbin\Netwatch_agent.exe'
if (-not (Test-Path $exe)) { throw "Not found: $exe" }
$found = (Get-Item $exe).VersionInfo.ProductVersion
if ("$found" -notlike "$Version*") { throw "The program is version '$found', not $Version" }

Write-Host '2. Checking the WiX tools'
if (-not (Test-Path "$WixDir\candle.exe")) {
    Write-Host '   Downloading WiX 3.14.1 (about 40 MB)'
    $zip = Join-Path $env:TEMP 'wix314-binaries.zip'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -UseBasicParsing -OutFile $zip 'https://github.com/wixtoolset/wix3/releases/download/wix3141rtm/wix314-binaries.zip'
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne '6AC824E1642D6F7277D0ED7EA09411A508F6116BA6FAE0AA5F2C7DAA2FF43D31') {
        throw 'The WiX download is not the expected file. Stopping.'
    }
    Expand-Archive $zip $WixDir -Force
}

Write-Host '3. Preparing the licence screen and the setup window'
New-Item -ItemType Directory -Force $OutDir | Out-Null
$text = [IO.File]::ReadAllText("$here\AGPL-3.0.txt") -replace '\\', '\\' -replace '([{}])', '\$1' -replace '\r?\n', "\par`r`n"
[IO.File]::WriteAllText("$OutDir\license.rtf", "{\rtf1\ansi\deff0{\fonttbl{\f0 Consolas;}}\f0\fs14`r`n$text}", [Text.Encoding]::ASCII)
& "$here\build-exe.ps1" -Version $Version -OutDir $OutDir -WindowOnly

Write-Host '4. Compiling the installer description (candle)'
& "$WixDir\candle.exe" -nologo -arch x64 -ext WixUIExtension -ext WixUtilExtension -ext WixFirewallExtension `
    "-dVersion=$Version" "-dAgentDir=$AgentDir" "-dInstallerDir=$here" "-dOutDir=$OutDir" `
    -out "$OutDir\Netwatch_Agent.wixobj" "$here\Netwatch_Agent.wxs"
if ($LASTEXITCODE) { throw 'candle failed, see the messages above' }

Write-Host '5. Packing everything into the MSI (light)'
$msi = "$OutDir\Netwatch_agent-$Version-x64.msi"
# ICE61 only warns that the same version may be installed over itself, which is intended.
& "$WixDir\light.exe" -nologo -sice:ICE61 -spdb -cultures:en-us -ext WixUIExtension -ext WixUtilExtension -ext WixFirewallExtension `
    -out $msi "$OutDir\Netwatch_Agent.wixobj"
if ($LASTEXITCODE) { throw 'light failed, see the messages above' }

Write-Host '6. Preparing the pages'
# In a process of its own, so that the MSI is closed again before the next step.
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$here\style-msi.ps1" -Msi $msi -WixDir $WixDir
if ($LASTEXITCODE) { throw 'The pages could not be changed, see the messages above' }

Write-Host '7. Making the setup .exe with the Netwatch logo'
& "$here\build-exe.ps1" -Version $Version -OutDir $OutDir
$exe = [IO.Path]::ChangeExtension($msi, 'exe')
Remove-Item "$OutDir\setup-window.exe", "$OutDir\license.rtf", "$OutDir\Netwatch_Agent.wixobj"   # only needed for building

Write-Host ''
Write-Host "Done: $msi"
Write-Host "      $exe"
Get-Item $msi, $exe | Select-Object Name, @{n='MB'; e={[math]::Round($_.Length / 1MB, 1)}}, LastWriteTime | Format-List
Get-FileHash $msi, $exe -Algorithm SHA256 | Select-Object @{n='Name'; e={Split-Path $_.Path -Leaf}}, Hash | Format-List
