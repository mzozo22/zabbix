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
    } elseif ($page -eq 'ProgressDlg' -and $name -in 'ActionText', 'StatusLabel') {
        # Hidden: text that keeps changing needs a grey box behind it. The bar shows the progress.
        Sql 'UPDATE `Control` SET `Attributes` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(([int]$attributes -band -bnot 1), $page, $name)
    } elseif ($type -eq 'Text') {
        if ($text -notlike '{\*') { $text = '{\NwWhite}' + $text }
        Sql 'UPDATE `Control` SET `Attributes` = ?, `Text` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(([int]$attributes -bor 0x10000), $text, $page, $name)
    }
}
Sql 'UPDATE `TextStyle` SET `Color` = ? WHERE `TextStyle` = ?' @(0xFFFFFF, 'WixUI_Font_Title')
Sql 'UPDATE `TextStyle` SET `Color` = ? WHERE `TextStyle` = ?' @(0xFFFFFF, 'WixUI_Font_Bigger')

# The licence check box, only as wide as its box. A check box can't have a see-through
# label, so the label is a text of its own next to it.
$accept = $controls | Where-Object { $_[0] -eq 'LicenseAgreementDlg' -and $_[1] -eq 'LicenseAcceptedCheckBox' }
if (-not $accept) { throw 'The licence page is not as expected.' }
Sql 'UPDATE `Control` SET `Y` = ?, `Width` = ?, `Height` = ? WHERE `Dialog_` = ? AND `Control` = ?' @(211, 10, 10, 'LicenseAgreementDlg', 'LicenseAcceptedCheckBox')
Sql 'INSERT INTO `Control` (`Dialog_`, `Control`, `Type`, `X`, `Y`, `Width`, `Height`, `Attributes`, `Text`) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)' @(
    'LicenseAgreementDlg', 'LicenseAcceptedLabel', 'Text', 35, 211, 300, 12, 0x30003, ('{\NwWhite}' + $accept[4].Replace('&', '')))

# Windows draws the controls in tab order, so the picture must come first. Otherwise it covers
# the buttons and boxes that come before it, until the mouse moves over them.
foreach ($page in $pages) {
    $first = @(Sql 'SELECT `Control_First` FROM `Dialog` WHERE `Dialog` = ?' @($page) 1)[0][0]
    $next = @{}
    Sql 'SELECT `Control`, `Control_Next` FROM `Control` WHERE `Dialog_` = ?' @($page) 2 | ForEach-Object { $next[$_[0]] = $_[1] }
    $picture = @($controls | Where-Object { $_[0] -eq $page -and $_[2] -eq 'Bitmap' })[0][1]
    # The other controls keep their order.
    $others = @()
    for ($name = $first; $name -and $name -notin $others; $name = $next[$name]) {
        if ($name -eq $picture) { $name = $next[$name]; if (-not $name -or $name -in $others) { break } }
        $others += $name
    }
    $order = @($picture) + $others
    for ($i = 0; $i -lt $order.Count; $i++) {
        Sql 'UPDATE `Control` SET `Control_Next` = ? WHERE `Dialog_` = ? AND `Control` = ?' @($order[($i + 1) % $order.Count], $page, $order[$i])
    }
    Sql 'UPDATE `Dialog` SET `Control_First` = ? WHERE `Dialog` = ?' @($picture, $page)
}

# Once the setup window has been shown, the rest of the screens part has nothing left to do.
$steps = @(Sql 'SELECT `Action`, `Condition`, `Sequence` FROM `InstallUISequence`' @() 3)
$window = [int]($steps | Where-Object { $_[0] -eq 'SetupWindow' })[2]
if (-not $window) { throw 'The setup window is missing from the MSI.' }
foreach ($s in $steps) {
    if ([int]$s[2] -gt $window -or [int]$s[2] -eq -1) {
        $condition = if ($s[1]) { "NOT NWWINDOW AND ($($s[1]))" } else { 'NOT NWWINDOW' }
        Sql 'UPDATE `InstallUISequence` SET `Condition` = ? WHERE `Action` = ?' @($condition, $s[0])
    }
}
Save
Write-Host "   $($pages.Count) pages"
