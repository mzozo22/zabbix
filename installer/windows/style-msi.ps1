# Gives every page of the finished MSI the blue Netwatch background with white text.
# The standard pages come from WiX and can't be changed in Netwatch_Agent.wxs, so this
# edits the tables that describe them. build-msi.ps1 runs it, before anything is signed.
param([Parameter(Mandatory)][string]$Msi, [string]$WixDir = 'C:\netwatch\wix314')
$ErrorActionPreference = 'Stop'

Add-Type -Path (Join-Path $WixDir 'Microsoft.Deployment.WindowsInstaller.dll')
$db = New-Object Microsoft.Deployment.WindowsInstaller.Database($Msi, [Microsoft.Deployment.WindowsInstaller.DatabaseOpenMode]::Transact)

# Runs one SQL statement. "?" stands for the next value. Returns the rows it finds, as arrays of text.
function Sql([string]$Text, [object[]]$Values = @(), [int]$Columns = 0) {
    $view = $db.OpenView($Text)
    $record = New-Object Microsoft.Deployment.WindowsInstaller.Record([Math]::Max(1, $Values.Count))
    for ($i = 0; $i -lt $Values.Count; $i++) {
        if ($Values[$i] -is [int]) { $record.SetInteger($i + 1, $Values[$i]) } else { $record.SetString($i + 1, [string]$Values[$i]) }
    }
    $view.Execute($record)
    while ($Columns -and ($row = $view.Fetch())) {
        , @(1..$Columns | ForEach-Object { $row.GetString($_) })
        $row.Close()
    }
    $record.Close()
    $view.Close()
}
function Save { $db.Commit(); $db.Close() }

$controls = @(Sql 'SELECT `Dialog_`, `Control`, `Type`, `Attributes`, `Text` FROM `Control`' @() 5)
$large = @(Sql 'SELECT `Dialog` FROM `Dialog` WHERE `Width` = 370 AND `Height` = 270' @() 1 | ForEach-Object { $_[0] })
# Only full-size pages that have a picture. Small question boxes stay as they are.
$pages = @($controls | Where-Object { $_[2] -eq 'Bitmap' -and $_[0] -in $large } | ForEach-Object { $_[0] } | Select-Object -Unique)

foreach ($c in $controls) {
    $page, $name, $type, $attributes, $text = $c
    if ($page -notin $pages) { continue }
    if ($type -eq 'Bitmap') {
        Sql 'UPDATE `Control` SET `X` = ?, `Y` = ?, `Width` = ?, `Height` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(0, 0, 370, 270, $page, $name)
    } elseif ($type -eq 'Line') {
        Sql 'DELETE FROM `Control` WHERE `Dialog_` = ? AND `Control` = ?' @($page, $name)
    } elseif ($type -eq 'Text' -and -not ($page -eq 'ProgressDlg' -and $name -in 'ActionText', 'StatusLabel')) {
        # Those two stay black on light grey: text that keeps changing would smear on a picture.
        if ($text -notlike '{\*') { $text = '{\NwWhite}' + $text }
        Sql 'UPDATE `Control` SET `Attributes` = ?, `Text` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(([int]$attributes -bor 0x10000), $text, $page, $name)
    }
}
Sql 'UPDATE `TextStyle` SET `Color` = ? WHERE `TextStyle` = ?' @(0xFFFFFF, 'WixUI_Font_Title')
Sql 'UPDATE `TextStyle` SET `Color` = ? WHERE `TextStyle` = ?' @(0xFFFFFF, 'WixUI_Font_Bigger')

Sql 'UPDATE `Control` SET `Width` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(280, 'ProgressDlg', 'ActionText')    # as wide as the bar below it

# The licence check box, only as wide as its box. A check box can't have a see-through
# label, so the label is a text of its own next to it.
$accept = $controls | Where-Object { $_[0] -eq 'LicenseAgreementDlg' -and $_[1] -eq 'LicenseAcceptedCheckBox' }
if (-not $accept) { throw 'The licence page is not as expected.' }
Sql 'UPDATE `Control` SET `Y` = ?, `Width` = ?, `Height` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(211, 10, 10, 'LicenseAgreementDlg', 'LicenseAcceptedCheckBox')
Sql 'INSERT INTO `Control` (`Dialog_`, `Control`, `Type`, `X`, `Y`, `Width`, `Height`, `Attributes`, `Text`) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)' @(
    'LicenseAgreementDlg', 'LicenseAcceptedLabel', 'Text', 35, 211, 300, 12, 0x30003, ('{\NwWhite}' + $accept[4].Replace('&', '')))
Save
Write-Host "   $($pages.Count) pages"
