# Puts the finished MSI into a setup .exe that shows the Netwatch logo. build-msi.ps1 runs this.
# After signing the MSI, run it again by itself, so that the .exe carries the signed one:
#   powershell -ExecutionPolicy Bypass -File build-exe.ps1
param(
    [string]$Version = '8.0.1',
    [string]$OutDir  = 'C:\netwatch\msi'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$name = "Netwatch_agent-$Version-x64"
$msi = Join-Path $OutDir "$name.msi"
$exe = Join-Path $OutDir "$name.exe"
if (-not (Test-Path $msi)) { throw "Not found: $msi" }

# The C# compiler that is part of Windows.
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { throw "Not found: $csc" }

$info = Join-Path $OutDir 'setup-version.cs'
[IO.File]::WriteAllText($info, "static partial class Setup { public const string Version = `"$Version.0`"; const string MsiName = `"$name.msi`"; }")
& $csc /nologo /target:winexe /platform:x64 /optimize+ "/out:$exe" "/win32icon:$here\netwatch.ico" "/win32manifest:$here\setup.manifest" `
    "/resource:$msi,msi" /reference:System.dll /reference:System.Windows.Forms.dll "$here\setup.cs" $info
$failed = $LASTEXITCODE
Remove-Item $info
if ($failed) { throw 'The setup .exe could not be made, see the messages above' }
