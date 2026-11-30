#Requires -Version 5.1
[CmdletBinding()]
param([switch]$SmokeTest)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Import-Module (Join-Path $PSScriptRoot 'UemWizard.psm1') -Force
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    throw 'Launch Start-UemInstallCriteria.cmd, or run this script with powershell.exe -STA.'
}
[Windows.Forms.Application]::EnableVisualStyles()

$script:state = @{
    Page = 0; Installer = $null; RunDirectory = $null; Worker = $null
    Report = $null; Busy = $false; LastStatus = ''; Cards = @(); SmokePassed = $false
}
$form = New-Object Windows.Forms.Form
$form.Text = 'UEM Install Criteria - Guided installation test'
$form.ClientSize = New-Object Drawing.Size(1000, 770)
$form.MinimumSize = New-Object Drawing.Size(1020, 810)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$form.AutoScaleMode = 'Font'

function Add-Label($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width, [int]$Height) {
    $control = New-Object Windows.Forms.Label
    $control.Text = $Text
    $control.SetBounds($X, $Y, $Width, $Height)
    $Parent.Controls.Add($control)
    $control
}
function Add-TextBox($Parent, [int]$X, [int]$Y, [int]$Width, [int]$Height, [switch]$Multiline, [switch]$ReadOnly) {
    $control = New-Object Windows.Forms.TextBox
    $control.SetBounds($X, $Y, $Width, $Height)
    $control.Multiline = [bool]$Multiline
    $control.ReadOnly = [bool]$ReadOnly
    if ($Multiline) { $control.ScrollBars = 'Vertical' }
    $Parent.Controls.Add($control)
    $control
}
function Add-Button($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width) {
    $control = New-Object Windows.Forms.Button
    $control.Text = $Text
    $control.SetBounds($X, $Y, $Width, 36)
    $Parent.Controls.Add($control)
    $control
}
function Show-UemError([string]$Message) {
    [void][Windows.Forms.MessageBox]::Show($form, $Message, 'UEM Install Criteria', 'OK', 'Error')
}

$heading = Add-Label $form '1. Select installer' 24 16 950 36
$heading.Font = New-Object Drawing.Font('Segoe UI', 17, [Drawing.FontStyle]::Bold)
$subtitle = Add-Label $form 'Select package  >  Review and consent  >  Install and observe  >  UEM settings' 24 60 950 32
$hostPanel = New-Object Windows.Forms.Panel
$hostPanel.SetBounds(24, 98, 950, 590)
$hostPanel.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($hostPanel)
$pages = @(
    foreach ($index in 0..3) {
        $panel = New-Object Windows.Forms.Panel
        $panel.Dock = 'Fill'
        $panel.AutoScroll = $true
        $panel.Visible = $false
        $hostPanel.Controls.Add($panel)
        $panel
    }
)
$back = Add-Button $form 'Back' 24 714 100
$next = Add-Button $form 'Next' 850 714 124
$back.Anchor = 'Bottom,Left'
$next.Anchor = 'Bottom,Right'
$footer = Add-Label $form 'No UEM settings are changed. Use a designated test device.' 140 722 695 30
$footer.Anchor = 'Bottom,Left,Right'

$null = Add-Label $pages[0] 'Installer (EXE or MSI)' 0 0 740 24
$installerPath = Add-TextBox $pages[0] 0 30 780 30 -ReadOnly
$browse = Add-Button $pages[0] 'Browse...' 795 27 140
$null = Add-Label $pages[0] 'Application name (used to match evidence; use the installed product name, not "Setup")' 0 82 935 26
$appName = Add-TextBox $pages[0] 0 112 935 30
$null = Add-Label $pages[0] 'Installation arguments (vendor-documented EXE switches; MSI defaults to /qn)' 0 163 935 26
$arguments = Add-TextBox $pages[0] 0 193 935 30
$null = Add-Label $pages[0] 'Inspection happens only after you choose a file. EXE switches are not guessed. Blank arguments may open the vendor installer UI.' 0 239 935 48
$packageInfo = Add-TextBox $pages[0] 0 300 935 240 -Multiline -ReadOnly

$null = Add-Label $pages[1] 'Installation context' 0 0 935 24
$context = New-Object Windows.Forms.ComboBox
$context.DropDownStyle = 'DropDownList'
$context.SetBounds(0, 30, 935, 30)
[void]$context.Items.AddRange(@('Machine-wide (administrator; UAC if needed)', 'Current Windows account (inherits this wizard''s privileges)'))
$context.SelectedIndex = 0
$pages[1].Controls.Add($context)
$null = Add-Label $pages[1] 'Discovery folders (one per line). Defaults follow the selected context; edit only if the app installs elsewhere.' 0 80 935 45
$roots = Add-TextBox $pages[1] 0 128 935 110 -Multiline
$null = Add-Label $pages[1] 'Evidence and report output folder (default: LocalAppData)' 0 246 760 24
$outputRoot = Add-TextBox $pages[1] 0 274 790 30
$outputBrowse = Add-Button $pages[1] 'Choose folder...' 805 271 130
$null = Add-Label $pages[1] 'Timeout (minutes)' 0 315 170 25
$timeout = New-Object Windows.Forms.NumericUpDown
$timeout.SetBounds(180, 313, 85, 30)
$timeout.Minimum = 1
$timeout.Maximum = 120
$timeout.Value = 20
$pages[1].Controls.Add($timeout)
$null = Add-Label $pages[1] 'Accepted exit codes (comma-separated)' 295 315 340 25
$successCodes = Add-TextBox $pages[1] 650 313 285 30
$review = Add-TextBox $pages[1] 0 353 935 95 -Multiline -ReadOnly
$consent = New-Object Windows.Forms.CheckBox
$consent.Text = 'I authorize installation on this test device and scoped file/process/registry collection.'
$consent.SetBounds(0, 466, 935, 32)
$pages[1].Controls.Add($consent)
$trustConsent = New-Object Windows.Forms.CheckBox
$trustConsent.Text = 'I reviewed the package publisher/signature and trust this installer and its arguments.'
$trustConsent.SetBounds(0, 507, 935, 32)
$pages[1].Controls.Add($trustConsent)

$progressText = Add-Label $pages[2] 'Preparing...' 0 0 935 110
$progressText.Font = New-Object Drawing.Font('Segoe UI', 12)
$progressBar = New-Object Windows.Forms.ProgressBar
$progressBar.SetBounds(0, 126, 935, 24)
$progressBar.Style = 'Marquee'
$pages[2].Controls.Add($progressBar)
$runLocation = Add-TextBox $pages[2] 0 170 935 70 -Multiline -ReadOnly
$null = Add-Label $pages[2] 'Complete vendor prompts if shown. Do not start a second installation. The wizard cannot prove when an updater/service handoff has finished.' 0 262 935 70
$analyze = Add-Button $pages[2] 'Installation finished - analyze' 0 356 360
$analyze.Enabled = $false
$stop = Add-Button $pages[2] 'Stop observation' 380 356 230
$openDuring = Add-Button $pages[2] 'Open results folder' 630 356 305
$null = Add-Label $pages[2] 'Stopping observation does NOT stop or roll back the installer. The utility never force-closes apps, uninstalls an app, or restarts Windows.' 0 421 935 80

$resultSummary = Add-Label $pages[3] 'Results' 0 0 935 62
$candidatePicker = New-Object Windows.Forms.ComboBox
$candidatePicker.DropDownStyle = 'DropDownList'
$candidatePicker.SetBounds(0, 72, 935, 30)
$pages[3].Controls.Add($candidatePicker)
$settingsText = Add-TextBox $pages[3] 0 117 935 300 -Multiline -ReadOnly
$settingsText.Anchor = 'Top,Left,Right'
$copy = Add-Button $pages[3] 'Copy UEM settings' 0 436 220
$open = Add-Button $pages[3] 'Open results folder' 235 436 220
$export = Add-Button $pages[3] 'Export settings...' 470 436 220
$evidence = Add-Button $pages[3] 'Show evidence / warnings' 705 436 230
$resultLocation = Add-TextBox $pages[3] 0 493 935 60 -Multiline -ReadOnly

function Set-UemPage([int]$Number) {
    $script:state.Page = $Number
    foreach ($index in 0..3) { $pages[$index].Visible = ($index -eq $Number) }
    $pages[$Number].BringToFront()
    $heading.Text = @('1. Select installer', '2. Review and consent', '3. Install and observe', '4. Configure UEM')[ $Number ]
    $back.Enabled = $Number -eq 1
    $next.Visible = $Number -ne 2
    $next.Text = @('Next', 'Install and observe', '', 'Close')[ $Number ]
    $next.Width = if ($Number -eq 1) { 200 } else { 124 }
    $next.Left = $form.ClientSize.Width - $next.Width - 26
}
function Set-UemDefaultRoots {
    $defaults = if ($context.SelectedIndex -eq 0) {
        @([Environment]::GetEnvironmentVariable('ProgramW6432'), ${env:ProgramFiles}, ${env:ProgramFiles(x86)}) |
            Where-Object { $_ -and [IO.Directory]::Exists($_) } | Select-Object -Unique
    }
    else { @([Environment]::GetFolderPath('LocalApplicationData')) }
    $roots.Text = $defaults -join [Environment]::NewLine
}
function Get-UemRootsFromForm {
    @($roots.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
}
function Update-UemReview {
    if ($null -eq $script:state.Installer) { return }
    $placeholder = Join-Path $outputRoot.Text '<automatic run folder>'
    $command = Get-UemInstallCommand -InstallerPath $installerPath.Text -Arguments $arguments.Text -RunDirectory $placeholder
    $review.Text = @(
        "Command: `"$($command.FilePath)`" $($command.Arguments)"
        "Account: $([Security.Principal.WindowsIdentity]::GetCurrent().Name). Never SYSTEM or another user."
        'Machine-wide mode requests elevation, but package scope still depends on vendor arguments.'
        "Files land in: $placeholder"
        'Reads EXE metadata under the selected folders and uninstall registrations. No user browsing data is intentionally collected; inventory can contain sensitive paths.'
    ) -join [Environment]::NewLine
}
function Show-UemCard {
    if ($candidatePicker.SelectedIndex -ge 0 -and $candidatePicker.SelectedIndex -lt $script:state.Cards.Count) {
        $settingsText.Text = Format-UemSettingsCard $script:state.Cards[$candidatePicker.SelectedIndex]
    }
}
function Show-UemResults($Report) {
    $script:state.Report = $Report
    $script:state.Cards = @($Report.Cards)
    $candidatePicker.Items.Clear()
    for ($index = 0; $index -lt $script:state.Cards.Count; $index++) {
        $card = $script:state.Cards[$index]
        [void]$candidatePicker.Items.Add("Candidate $($index + 1) - $($card.Type): $($card.Target)")
    }
    $warningCount = @($Report.Run.CollectionIssues).Count
    $suppressedCount = if ($null -ne $Report.PSObject.Properties['SuppressedCandidates']) { @($Report.SuppressedCandidates).Count } else { 0 }
    $resultSummary.Text = "$($script:state.Cards.Count) proposed criteria; $suppressedCount unsafe registry candidate(s) suppressed; $warningCount collection warning(s). Order groups types, not strength. Review evidence and test in UEM."
    $copy.Enabled = $script:state.Cards.Count -gt 0
    if ($script:state.Cards.Count) { $candidatePicker.SelectedIndex = 0 }
    else { $settingsText.Text = 'No matching changed criteria found. Check the application name, discovery folders, existing installation state, and vendor installation results. Show evidence for collection warnings.' }
    $resultLocation.Text = "Evidence and readable settings saved automatically:`r`n$($script:state.RunDirectory)"
    Set-UemPage 3
}
function Open-UemRunFolder {
    if ($script:state.RunDirectory) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($script:state.RunDirectory)`"" | Out-Null }
}

$browse.Add_Click({
    $dialog = New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter = 'Windows installers (*.exe;*.msi)|*.exe;*.msi'
    try {
        if ($dialog.ShowDialog($form) -ne 'OK') { return }
        $form.UseWaitCursor = $true
        $script:state.Installer = $null
        $next.Enabled = $false
        Import-Module (Join-Path $PSScriptRoot 'UemInstallCriteria.psm1')
        $info = Get-UemInstallerInfo -Path $dialog.FileName
        $script:state.Installer = $info
        $installerPath.Text = $info.Path
        $product = [string]$info.Properties.ProductName
        $appName.Text = if ($product -and $product -notmatch '(?i)installer|updater|setup') { $product } else { '' }
        $arguments.Text = if ($info.Kind -eq 'MSI') { '/qn' } else { '' }
        $successCodes.Text = if ($info.Kind -eq 'MSI') { '0,3010,1641' } else { '0' }
        $packageInfo.Text = @(
            "Kind: $($info.Kind)"
            "Signature: $($info.SignatureStatus)"
            "Publisher: $($info.Signer)"
            "SHA256: $($info.SHA256)"
            ''
            ($info.Properties | Format-List | Out-String)
            'Bootstrapper metadata may describe the updater, not the installed app. Review the application name above.'
        ) -join [Environment]::NewLine
        $next.Enabled = $true
    }
    catch { Show-UemError $_.Exception.Message }
    finally { $form.UseWaitCursor = $false; $dialog.Dispose() }
})
$context.Add_SelectedIndexChanged({
    Set-UemDefaultRoots
    $consent.Checked = $false
})
$outputBrowse.Add_Click({
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Choose where this run saves evidence and reports. The utility creates a unique app-and-timestamp subfolder.'
    $dialog.ShowNewFolderButton = $true
    $initial = $outputRoot.Text.Trim()
    while ($initial -and -not [IO.Directory]::Exists($initial)) { $initial = [IO.Path]::GetDirectoryName($initial) }
    if ($initial) { $dialog.SelectedPath = $initial }
    try {
        if ($dialog.ShowDialog($form) -eq 'OK') {
            $outputRoot.Text = $dialog.SelectedPath
            $consent.Checked = $false
        }
    }
    catch { Show-UemError "Could not choose output folder: $($_.Exception.Message)" }
    finally { $dialog.Dispose() }
})
$back.Add_Click({ Set-UemPage 0 })
$candidatePicker.Add_SelectedIndexChanged({ Show-UemCard })
$copy.Add_Click({
    try { [Windows.Forms.Clipboard]::SetText($settingsText.Text) }
    catch { Show-UemError "Could not copy settings: $($_.Exception.Message)" }
})
$open.Add_Click({ try { Open-UemRunFolder } catch { Show-UemError $_.Exception.Message } })
$openDuring.Add_Click({ try { Open-UemRunFolder } catch { Show-UemError $_.Exception.Message } })
$export.Add_Click({
    $dialog = New-Object Windows.Forms.SaveFileDialog
    $dialog.Filter = 'Readable settings (*.txt)|*.txt'
    $dialog.FileName = 'UEM-settings.txt'
    $dialog.OverwritePrompt = $true
    try {
        if ($dialog.ShowDialog($form) -eq 'OK') {
            [IO.File]::Copy((Join-Path $script:state.RunDirectory 'UEM-settings.txt'), $dialog.FileName, $true)
        }
    }
    catch { Show-UemError "Export failed: $($_.Exception.Message)" }
    finally { $dialog.Dispose() }
})
$evidence.Add_Click({
    try {
        $detail = New-Object Windows.Forms.Form
        $detail.Text = 'Collection evidence, warnings, and limitations'
        $detail.Size = New-Object Drawing.Size(900, 650)
        $detail.StartPosition = 'CenterParent'
        $detail.Font = $form.Font
        $text = New-Object Windows.Forms.TextBox
        $text.Multiline = $true
        $text.ReadOnly = $true
        $text.ScrollBars = 'Both'
        $text.WordWrap = $false
        $text.Dock = 'Fill'
        $text.Text = [IO.File]::ReadAllText((Join-Path $script:state.RunDirectory 'report.json'))
        $detail.Controls.Add($text)
        [void]$detail.ShowDialog($form)
        $detail.Dispose()
    }
    catch { Show-UemError $_.Exception.Message }
})
$analyze.Add_Click({
    try {
        [IO.File]::WriteAllText((Join-Path $script:state.RunDirectory 'confirm.request'), 'User confirmed installation is finished.')
        $analyze.Enabled = $false
        $progressText.Text = 'Confirmation recorded. Preparing final collection...'
    }
    catch { Show-UemError $_.Exception.Message }
})
$stop.Add_Click({
    $choice = [Windows.Forms.MessageBox]::Show($form, 'Stop observation? Installation may continue. This does not terminate any installer, undo changes, or produce verified settings.', 'Stop observation', 'YesNo', 'Warning')
    if ($choice -eq 'Yes') {
        try {
            [IO.File]::WriteAllText((Join-Path $script:state.RunDirectory 'stop.request'), 'User stopped observation.')
            $stop.Enabled = $false
            $progressText.Text = 'Stopping observation. Leave the wizard open while the worker finishes cleanup.'
        }
        catch { Show-UemError $_.Exception.Message }
    }
})

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if (-not $script:state.Busy) { return }
    try {
        $path = Join-Path $script:state.RunDirectory 'status.json'
        if ([IO.File]::Exists($path)) {
            $status = Read-UemRunJson -Path $path
            $progressText.Text = "$($status.State)`r`n$($status.Message)"
            $analyze.Enabled = $status.State -eq 'AwaitingConfirmation' -and -not [IO.File]::Exists((Join-Path $script:state.RunDirectory 'confirm.request'))
            if ($status.State -in @('Finished', 'Failed')) {
                $script:state.LastStatus = $status.State
            }
        }
        $script:state.Worker.Refresh()
        if ($script:state.Worker.HasExited) {
            $timer.Stop()
            $script:state.Busy = $false
            $stop.Enabled = $false
            $analyze.Enabled = $false
            $progressBar.Style = 'Blocks'
            if ($script:state.LastStatus -eq 'Finished') {
                Show-UemResults (Read-UemRunJson -Path (Join-Path $script:state.RunDirectory 'report.json'))
            }
            else {
                if ($script:state.LastStatus -ne 'Failed') { $progressText.Text = "Worker exited unexpectedly. No verified results were produced. See worker-stderr.txt in the results folder.`r`n$($script:state.RunDirectory)" }
                $next.Visible = $true
                $next.Text = 'Close'
                $script:state.Page = 3
            }
            $script:state.Worker.Dispose()
        }
    }
    catch {
        $progressText.Text = "Could not read run progress: $($_.Exception.Message). Retrying. Installation/observation may still be running. Evidence: $($script:state.RunDirectory)"
        $analyze.Enabled = $false
        $script:state.Worker.Refresh()
        if ($script:state.Worker.HasExited) {
            $timer.Stop()
            $script:state.Busy = $false
            $stop.Enabled = $false
            $progressBar.Style = 'Blocks'
            $next.Visible = $true
            $next.Text = 'Close'
            $script:state.Page = 3
            $script:state.Worker.Dispose()
        }
    }
})

$next.Add_Click({
    try {
        if ($script:state.Page -eq 3) { $form.Close(); return }
        if ($script:state.Page -eq 0) {
            if ($null -eq $script:state.Installer) { throw 'Choose an installer first.' }
            if (([regex]::Replace($appName.Text, '[^\p{L}\p{Nd}]', '')).Length -lt 3) { throw 'Enter the installed application name (at least three letters or digits).' }
            Update-UemReview
            $consent.Checked = $false
            $trustConsent.Checked = $false
            Set-UemPage 1
            return
        }
        if (-not $consent.Checked -or -not $trustConsent.Checked) { throw 'Review the package/command and select both consent boxes before installation.' }
        $selectedRoots = @(Get-UemRootsFromForm)
        if ($selectedRoots.Count -eq 0) { throw 'Choose at least one discovery folder.' }
        $selectedOutput = $outputRoot.Text.Trim()
        if (-not [IO.Path]::IsPathRooted($selectedOutput) -or [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($selectedOutput)) {
            throw 'Choose an absolute output folder path without wildcards.'
        }
        $selectedOutput = [IO.Path]::GetFullPath($selectedOutput)
        if ([IO.File]::Exists($selectedOutput)) { throw 'The output folder path is an existing file.' }
        foreach ($root in $selectedRoots) {
            if (-not [IO.Path]::IsPathRooted($root) -or -not [IO.Directory]::Exists($root)) { throw "Discovery folder must be an existing absolute path: $root" }
            if ([IO.Path]::GetFullPath($root).TrimEnd('\') -eq [IO.Path]::GetPathRoot($root).TrimEnd('\')) { throw 'Choose application folders, not an entire drive.' }
        }
        $codes = @(
            foreach ($value in ($successCodes.Text -split ',')) {
                $code = 0
                if (-not [int]::TryParse($value.Trim(), [ref]$code)) { throw 'Accepted exit codes must be comma-separated integers.' }
                $code
            }
        )
        Update-UemReview
        $choice = [Windows.Forms.MessageBox]::Show($form, "Run this installation on this device?`r`n`r`n$($review.Text)`r`n`r`nSave work first. EXE packages can restart Windows if their vendor arguments allow it.", 'Confirm installation', 'YesNo', 'Warning')
        if ($choice -ne 'Yes') { return }
        $script:state.RunDirectory = New-UemRunDirectory -AppName $appName.Text.Trim() -BasePath $selectedOutput
        $configuration = [pscustomobject]@{
            AppName = $appName.Text.Trim(); InstallerPath = $installerPath.Text
            InstallerSHA256 = $script:state.Installer.SHA256; Arguments = $arguments.Text
            Roots = $selectedRoots; Context = if ($context.SelectedIndex -eq 0) { 'Machine' } else { 'CurrentUser' }
            UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            TimeoutSeconds = [int]$timeout.Value * 60; SettleSeconds = 15; SuccessCodes = $codes; Consent = $true
        }
        Write-UemRunJson -Path (Join-Path $script:state.RunDirectory 'configuration.json') -Value $configuration
        $workerPath = Join-Path $PSScriptRoot 'Invoke-UemWizardWorker.ps1'
        $start = @{
            FilePath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
            ArgumentList = "-NoProfile -File `"$workerPath`" -RunDirectory `"$($script:state.RunDirectory)`""
            PassThru = $true; WindowStyle = 'Hidden'
        }
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if ($context.SelectedIndex -eq 0 -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $start.Verb = 'RunAs'
        }
        else {
            $start.RedirectStandardOutput = Join-Path $script:state.RunDirectory 'worker-stdout.txt'
            $start.RedirectStandardError = Join-Path $script:state.RunDirectory 'worker-stderr.txt'
        }
        $script:state.Worker = Start-Process @start
        $script:state.Busy = $true
        $runLocation.Text = "All evidence is saved automatically here:`r`n$($script:state.RunDirectory)"
        $progressText.Text = 'Starting worker. No installation occurs until its preflight and baseline finish.'
        Set-UemPage 2
        $timer.Start()
    }
    catch { Show-UemError $_.Exception.Message }
})
$form.Add_FormClosing({
    param($Sender, $EventArgs)
    if ($script:state.Busy) {
        $EventArgs.Cancel = $true
        [void][Windows.Forms.MessageBox]::Show($form, 'Observation is active. Use Stop observation, then wait for cleanup before closing. Stopping observation does not stop installation.', 'Observation is active', 'OK', 'Information')
    }
})

Set-UemDefaultRoots
$outputRoot.Text = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'UemInstallCriteria\Runs'
Set-UemPage 0
if ($SmokeTest) {
    $form.Opacity = 0
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
        $candidate = [pscustomobject]@{
            Type = 'File'; Target = 'C:\SyntheticApp\SyntheticApp.exe'; ObservedVersion = '1.2.3.4'
            Evidence = 'Synthetic UI smoke test'; Caveat = 'No installation or inventory performed.'
        }
        $script:state.RunDirectory = 'C:\SyntheticEvidence'
        Show-UemResults ([pscustomobject]@{
            Cards = @((ConvertTo-UemSettingsCard $candidate))
            SuppressedCandidates = @()
            Run = [pscustomobject]@{ CollectionIssues = @() }
        })
        if ($settingsText.Text -notmatch 'Greater than or equal to' -or -not $copy.Enabled -or $pages[3].Visible -ne $true) {
            throw 'Wizard settings-card smoke test failed.'
        }
        if ($candidatePicker.Items[0] -notlike 'Candidate 1 - File:*' -or $resultSummary.Text -notmatch 'not strength' -or $settingsText.Text -notmatch 'does not indicate recommendation strength') {
            throw 'Wizard must label candidates neutrally, not rank recommendation strength.'
        }
        if ($outputRoot.Text -ne (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'UemInstallCriteria\Runs')) {
            throw 'Wizard default output destination is incorrect.'
        }
        $script:state.SmokePassed = $true
        $form.Close()
    })
}
try {
    [void]$form.ShowDialog()
    if ($SmokeTest -and -not $script:state.SmokePassed) { throw 'Wizard smoke test did not complete.' }
    if ($SmokeTest) { Write-Output 'PASS: wizard initializes, displays a synthetic UEM card, and closes without collection or installation.' }
}
finally {
    $timer.Stop()
    $timer.Dispose()
    $form.Dispose()
}
