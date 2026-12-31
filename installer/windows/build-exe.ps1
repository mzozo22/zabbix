# Puts the finished MSI into the setup .exe, which has the Netwatch logo and its own window. build-msi.ps1 runs this.
# With -WindowOnly it makes the same program without an MSI inside; that one goes into the MSI.
# After signing the MSI, run it again by itself, so that the .exe carries the signed one:
#   powershell -ExecutionPolicy Bypass -File build-exe.ps1
param(
    [string]$Version = '8.0.1',
    [string]$OutDir  = 'C:\netwatch\msi',
    [switch]$WindowOnly
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$name = "Netwatch_agent-$Version-x64"
$msi = Join-Path $OutDir "$name.msi"
$exe = Join-Path $OutDir "$name.exe"
$inside = @("/resource:$msi,msi")
if ($WindowOnly) { $exe = Join-Path $OutDir 'setup-window.exe'; $inside = @() }
elseif (-not (Test-Path $msi)) { throw "Not found: $msi" }

# The C# compiler that is part of Windows.
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { throw "Not found: $csc" }

$info = Join-Path $OutDir 'setup-version.cs'
[IO.File]::WriteAllText($info, "static partial class Setup { public const string Version = `"$Version.0`"; const string MsiName = `"$name.msi`"; }")
& $csc /nologo /target:winexe /platform:x64 /optimize+ "/out:$exe" "/win32icon:$here\netwatch.ico" "/win32manifest:$here\setup.manifest" `
    $inside "/resource:$here\netwatch.ico,icon" "/resource:$here\window-welcome.jpg,welcome" "/resource:$here\window-page.jpg,page" "/resource:$here\AGPL-3.0.txt,licence" `
    /reference:System.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.ServiceProcess.dll `
    "$here\setup.cs" "$here\window.cs" "$here\windows-installer.cs" $info
$failed = $LASTEXITCODE
Remove-Item $info
if ($failed) { throw 'The setup .exe could not be made, see the messages above' }
