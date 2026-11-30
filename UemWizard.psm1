Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'UemInstallCriteria.psm1')

function Write-UemRunJson {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()]$Value)
    $temporary = "$Path.writing"
    [IO.File]::WriteAllText($temporary, (ConvertTo-Json -InputObject $Value -Depth 15), (New-Object Text.UTF8Encoding($false)))
    if ([IO.File]::Exists($Path)) {
        $backup = "$Path.previous"
        [IO.File]::Replace($temporary, $Path, $backup)
        [IO.File]::Delete($backup)
    }
    else { [IO.File]::Move($temporary, $Path) }
}

function Read-UemRunJson {
    param([Parameter(Mandatory)][string]$Path)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    $reader = New-Object IO.StreamReader($stream)
    try { $reader.ReadToEnd() | ConvertFrom-Json }
    finally { $reader.Dispose() }
}

function New-UemRunDirectory {
    param(
        [Parameter(Mandatory)][string]$AppName,
        [string]$BasePath = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'UemInstallCriteria\Runs')
    )
    if (-not [IO.Path]::IsPathRooted($BasePath) -or [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($BasePath)) {
        throw 'Choose an absolute output folder path without wildcards.'
    }
    $BasePath = [IO.Path]::GetFullPath($BasePath)
    if ([IO.File]::Exists($BasePath)) { throw "Output folder path is an existing file: $BasePath" }
    $safeName = [regex]::Replace($AppName, '[^a-zA-Z0-9_-]', '-').Trim('-')
    if (-not $safeName) { $safeName = 'Application' }
    if ($safeName.Length -gt 50) { $safeName = $safeName.Substring(0, 50) }
    $name = '{0}-{1}-{2}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $safeName, ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $path = Join-Path $BasePath $name
    [void][IO.Directory]::CreateDirectory($path)
    $path
}

function Get-UemInstallCommand {
    param([Parameter(Mandatory)][string]$InstallerPath, [string]$Arguments, [Parameter(Mandatory)][string]$RunDirectory)
    $file = Get-Item -LiteralPath $InstallerPath -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Extension -notin @('.exe', '.msi')) { throw 'Choose an EXE or MSI installer.' }
    if ($file.Extension -eq '.msi') {
        if ($Arguments -match '(?i)(?:^|\s)/(?:i|package|x|uninstall|forcerestart|promptrestart)(?:\s|$|")|REBOOT\s*=') {
            throw 'MSI arguments must not replace the package operation or restart controls.'
        }
        [pscustomobject]@{
            FilePath = "$env:SystemRoot\System32\msiexec.exe"
            Arguments = '/i "{0}" /norestart REBOOT=ReallySuppress /L*v "{1}" {2}' -f $file.FullName, (Join-Path $RunDirectory 'msi-install.log'), $Arguments
        }
    }
    else { [pscustomobject]@{ FilePath = $file.FullName; Arguments = [string]$Arguments } }
}

function Get-UemDiscoverySnapshot {
    param(
        [Parameter(Mandatory)][string[]]$Roots,
        [switch]$IncludeCurrentUser,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Issues,
        [scriptblock]$CheckStop = {}
    )
    $files = New-Object 'System.Collections.Generic.List[object]'
    $visited = @{}
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    foreach ($root in $Roots) {
        if (-not [IO.Path]::IsPathRooted($root) -or [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($root)) {
            throw "Discovery roots must be absolute folders without wildcards: $root"
        }
        $full = [IO.Path]::GetFullPath($root).TrimEnd('\')
        if ($full -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) { throw 'Choose application folders, not an entire drive.' }
        if (-not [IO.Directory]::Exists($full)) { throw "Discovery folder does not exist: $full" }
        $queue.Enqueue($full)
    }
    while ($queue.Count) {
        & $CheckStop
        $directory = $queue.Dequeue()
        if ($visited.ContainsKey($directory)) { continue }
        $visited[$directory] = $true
        if ($visited.Count -gt 100000) { throw 'Discovery exceeded 100,000 folders. Narrow the discovery scope.' }
        try {
            $attributes = [IO.File]::GetAttributes($directory)
            if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                $Issues.Add("Skipped linked/reparse folder: $directory")
                continue
            }
            $paths = [IO.Directory]::GetFiles($directory, '*.exe')
            $children = [IO.Directory]::GetDirectories($directory)
        }
        catch [UnauthorizedAccessException] {
            $Issues.Add("Cannot read folder: $directory ($($_.Exception.Message))")
            continue
        }
        catch [IO.IOException] {
            $Issues.Add("Cannot enumerate folder: $directory ($($_.Exception.Message))")
            continue
        }
        foreach ($child in $children) { $queue.Enqueue($child) }
        foreach ($path in $paths) {
            & $CheckStop
            try {
                $item = New-Object IO.FileInfo($path)
                $item.Refresh()
                if (-not $item.Exists) { throw [IO.IOException]::new('File disappeared during collection.') }
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                    $Issues.Add("Skipped linked/reparse executable: $path")
                    continue
                }
                $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($path)
                $files.Add([pscustomobject]@{
                    Path = $path; Exists = $true; FileVersion = $version.FileVersion; SHA256 = $null
                    Length = $item.Length; LastWriteTimeUtc = $item.LastWriteTimeUtc.ToString('o')
                    ProductName = $version.ProductName; TouchedDuringRun = $false
                })
                if ($files.Count -gt 30000) { throw 'Discovery exceeded 30,000 executables. Narrow the discovery scope.' }
            }
            catch [UnauthorizedAccessException] { $Issues.Add("Cannot inspect executable: $path ($($_.Exception.Message))") }
            catch [IO.IOException] { $Issues.Add("Cannot inspect executable: $path ($($_.Exception.Message))") }
        }
    }
    [pscustomobject]@{
        SchemaVersion = 1; CapturedAtUtc = [DateTime]::UtcNow.ToString('o')
        ComputerName = [Environment]::MachineName
        UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        IncludeCurrentUser = [bool]$IncludeCurrentUser
        Files = @($files.ToArray())
        UninstallEntries = @(Get-UemUninstallEntriesForWizard -IncludeCurrentUser:$IncludeCurrentUser)
    }
}

function Get-UemUninstallEntriesForWizard {
    param([switch]$IncludeCurrentUser)
    & (Get-Module UemInstallCriteria) { param($Include) Get-UemUninstallEntries -IncludeCurrentUser:$Include } ([bool]$IncludeCurrentUser)
}

function ConvertTo-UemSettingsCard {
    param([Parameter(Mandatory)]$Candidate)
    $settings = New-Object 'System.Collections.Generic.List[object]'
    $settings.Add([pscustomobject]@{ Field = 'When to Call Install Complete'; Value = 'Defining Criteria' })
    switch ($Candidate.Type) {
        'File' {
            $settings.Add([pscustomobject]@{ Field = 'Criteria type'; Value = 'File Exists' })
            $settings.Add([pscustomobject]@{ Field = 'Path'; Value = [IO.Path]::GetDirectoryName($Candidate.Target) })
            $settings.Add([pscustomobject]@{ Field = 'File name'; Value = [IO.Path]::GetFileName($Candidate.Target) })
            $version = $null
            if ([version]::TryParse([string]$Candidate.ObservedVersion, [ref]$version)) {
                $settings.Add([pscustomobject]@{ Field = 'Version comparison'; Value = 'Greater than or equal to' })
                $settings.Add([pscustomobject]@{ Field = 'Version'; Value = $version.ToString() })
            }
        }
        'Registry' {
            $parts = $Candidate.Target -split '\\', 2
            $settings.Add([pscustomobject]@{ Field = 'Criteria type'; Value = 'Registry Exists' })
            $settings.Add([pscustomobject]@{ Field = 'Hive'; Value = $parts[0] })
            $settings.Add([pscustomobject]@{ Field = 'Key path'; Value = $parts[1] })
            $settings.Add([pscustomobject]@{ Field = 'Registry view'; Value = $Candidate.RegistryView })
            if ($Candidate.ValueName) {
                $settings.Add([pscustomobject]@{ Field = 'Value name'; Value = $Candidate.ValueName })
                $settings.Add([pscustomobject]@{ Field = 'Version comparison'; Value = $Candidate.VersionComparison })
                $settings.Add([pscustomobject]@{ Field = 'Version'; Value = $Candidate.VersionValue })
            }
        }
        'MSI product code' {
            $settings.Add([pscustomobject]@{ Field = 'Criteria type'; Value = 'App Exists (MSI product code)' })
            $settings.Add([pscustomobject]@{ Field = 'Product code'; Value = $Candidate.Target })
        }
        default { throw "Unsupported recommendation type: $($Candidate.Type)" }
    }
    $guidance = 'Validate the proposed condition through the UEM agent before deployment. Console field labels can vary by version.'
    if ($Candidate.Type -eq 'Registry') {
        $guidance += ' Use the indicated registry view; do not combine manual WOW6432Node insertion with automatic redirection.'
        if ($Candidate.ValueName) {
            $guidance += ' Verify your UEM version supports version comparison for Registry Exists. This value comparison prevents an older DisplayVersion from satisfying the condition.'
        }
        else {
            $guidance += ' This key was newly observed after installation; verify that it is app-specific and use UEM post-install validation.'
        }
    }
    if ($Candidate.Type -eq 'MSI product code') { $guidance += ' Confirm user/machine context. Product codes may change between releases.' }
    [pscustomobject]@{
        Type = $Candidate.Type; Target = $Candidate.Target; Settings = @($settings.ToArray())
        Why = $Candidate.Evidence; Caveat = $Candidate.Caveat; Guidance = $guidance
        Validation = 'Observed locally; not evaluated by the UEM agent.'
    }
}

function Format-UemSettingsCard {
    param([Parameter(Mandatory)]$Card)
    $lines = @('PROPOSED UEM WTIC SETTINGS', 'Candidate order does not indicate recommendation strength.')
    $lines += @($Card.Settings | ForEach-Object { '{0}: {1}' -f $_.Field, $_.Value })
    $lines += @('', "Why: $($Card.Why)", "Caution: $($Card.Caveat)", $Card.Guidance, "Validation: $($Card.Validation)")
    $lines -join [Environment]::NewLine
}

function Get-UemDiscoveryReport {
    param(
        [Parameter(Mandatory)]$Before,
        [Parameter(Mandatory)]$After,
        [Parameter(Mandatory)][string]$AppName,
        [string[]]$TouchedPaths = @(),
        [string]$InstallerPath,
        [string[]]$Roots = @()
    )
    $oldFiles = @{}
    $newFiles = @{}
    foreach ($file in @($Before.Files)) { $oldFiles[$file.Path] = $file }
    foreach ($file in @($After.Files)) { $newFiles[$file.Path] = $file }
    $touched = @{}
    foreach ($path in $TouchedPaths) { $touched[$path] = $true }
    $allPaths = @(@($oldFiles.Keys) + @($newFiles.Keys) | Sort-Object -Unique)
    $normalized = [regex]::Replace($AppName, '[^\p{L}\p{Nd}]', '').ToLowerInvariant()
    if ($normalized.Length -lt 3) { throw 'Use an application name containing at least three letters or digits.' }
    $beforeList = New-Object 'System.Collections.Generic.List[object]'
    $afterList = New-Object 'System.Collections.Generic.List[object]'
    foreach ($path in $allPaths) {
        $relative = $path
        foreach ($root in @($Roots | Sort-Object Length -Descending)) {
            $prefix = $root.TrimEnd('\') + '\'
            if ($path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                $relative = $path.Substring($prefix.Length)
                break
            }
        }
        if ($path -eq $InstallerPath -or $relative -match '(?i)(?:^|\\)(?:temp|cache|caches|installer|installers|setup|updates?|updater|package cache)\\') { continue }
        if ([IO.Path]::GetFileName($path) -match '(?i)^(?:unins\d*|uninstall(?:er)?|setup|update(?:r)?|crashpad_handler|notification_helper)\.exe$') { continue }
        $file = $newFiles[$path]
        if ($null -eq $file) { continue }
        $searchable = [regex]::Replace(("$path $($file.ProductName)"), '[^\p{L}\p{Nd}]', '').ToLowerInvariant()
        if (-not $searchable.Contains($normalized)) { continue }
        $old = $oldFiles[$path]
        if ($null -eq $old) {
            $old = [pscustomobject]@{ Path = $path; Exists = $false; FileVersion = $null; SHA256 = $null; Length = 0; LastWriteTimeUtc = ''; TouchedDuringRun = $false }
        }
        $file.TouchedDuringRun = $touched.ContainsKey($path)
        $beforeList.Add($old)
        $afterList.Add($file)
    }
    $beforeCopy = $Before.PSObject.Copy()
    $afterCopy = $After.PSObject.Copy()
    $beforeCopy.Files = @($beforeList.ToArray())
    $afterCopy.Files = @($afterList.ToArray())
    $report = Compare-UemSnapshot -Before $beforeCopy -After $afterCopy -AppName $AppName
    foreach ($candidate in $report.Candidates) {
        if ($candidate.Type -eq 'File') {
            $candidate.Evidence = 'Executable matched the application name in its normalized path or product metadata and appeared, changed metadata, or received an observed file event.'
            $candidate.Caveat = 'Name matching and changes are not causal proof. Confirm this is the main app, not an updater/helper. Metadata-only comparison can miss changes; an unchanged existing version can satisfy this condition.'
        }
    }
    $report.Limitations = @(
        'Recommendations are hypotheses, not proof of installation success or UEM validation.'
        'Only EXEs under selected roots and uninstall registrations were collected. Reparse points were skipped.'
        'Executable content is not hashed during discovery. Comparison uses file version, length, last-write time, and observed file events.'
        'Name filtering and temporary-folder exclusions are heuristic; concurrent activity can contaminate results.'
        'Registry version recommendations use the uninstall DisplayVersion value; verify UEM version-comparison support and registry view.'
        'Pre-existing registration keys without a comparable increasing version are suppressed instead of recommending key existence.'
        'Nonexistence recommendations and arbitrary registry-value discovery are not implemented.'
        'Process polling can miss short-lived descendants; service/task handoffs are not reliably attributable. User confirmation is required.'
    )
    $report | Add-Member -NotePropertyName Cards -NotePropertyValue @($report.Candidates | ForEach-Object { ConvertTo-UemSettingsCard $_ })
    $report
}

function Invoke-UemWizardRun {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Configuration,
        [Parameter(Mandatory)][string]$RunDirectory,
        [Parameter(Mandatory)][scriptblock]$OnProgress,
        [Parameter(Mandatory)][scriptblock]$GetControl
    )
    if (-not $Configuration.Consent) { throw 'Explicit installation consent is required.' }
    if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne $Configuration.UserSid) {
        throw 'The worker must run as the same Windows account. Elevation with different credentials is not supported.'
    }
    if ($Configuration.Context -notin @('Machine', 'CurrentUser')) { throw 'Unsupported installation context.' }
    if ($Configuration.Context -eq 'Machine') {
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Machine-wide testing requires administrator elevation.' }
    }
    if ([int]$Configuration.TimeoutSeconds -lt 1 -or [int]$Configuration.TimeoutSeconds -gt 7200) { throw 'Timeout must be between 1 and 7200 seconds.' }
    if ([int]$Configuration.SettleSeconds -lt 1 -or [int]$Configuration.SettleSeconds -gt 120) { throw 'Settle interval must be between 1 and 120 seconds.' }
    $command = Get-UemInstallCommand -InstallerPath $Configuration.InstallerPath -Arguments $Configuration.Arguments -RunDirectory $RunDirectory
    $issues = New-Object 'System.Collections.Generic.List[string]'
    $watchers = New-Object 'System.Collections.Generic.List[object]'
    $subscriptions = New-Object 'System.Collections.Generic.List[string]'
    $touches = @{}
    $processes = @{}
    $checkStop = {
        if ((& $GetControl) -eq 'Stop') { throw [OperationCanceledException]::new('Observation stopped by user. No installer process was terminated; installation may still be running.') }
    }.GetNewClosure()
    $process = $null
    try {
        & $OnProgress 'Inspecting' 'Inspecting the supplied installer. No installation has started.'
        $installer = Get-UemInstallerInfo -Path $Configuration.InstallerPath
        if ($installer.SHA256 -ne $Configuration.InstallerSHA256) { throw 'Installer changed since review. Select it again before running.' }
        Write-UemRunJson -Path (Join-Path $RunDirectory 'installer.json') -Value $installer
        & $OnProgress 'Baseline' 'Collecting executable metadata and uninstall registrations in the approved scope.'
        $before = Get-UemDiscoverySnapshot -Roots $Configuration.Roots -IncludeCurrentUser:($Configuration.Context -eq 'CurrentUser') -Issues $issues -CheckStop $checkStop
        Write-UemRunJson -Path (Join-Path $RunDirectory 'before.json') -Value $before
        foreach ($root in $Configuration.Roots) {
            $watcher = New-Object IO.FileSystemWatcher($root, '*.exe')
            $watchers.Add($watcher)
            $watcher.IncludeSubdirectories = $true
            $watcher.NotifyFilter = [IO.NotifyFilters]::FileName -bor [IO.NotifyFilters]::LastWrite -bor [IO.NotifyFilters]::Size
            foreach ($eventName in @('Created', 'Changed', 'Deleted', 'Renamed', 'Error')) {
                $id = 'UemWizard-' + [guid]::NewGuid().ToString('N')
                $subscriptions.Add($id)
                Register-ObjectEvent -InputObject $watcher -EventName $eventName -SourceIdentifier $id | Out-Null
            }
            $watcher.EnableRaisingEvents = $true
        }
        & $checkStop
        & $OnProgress 'Running' 'Starting installation. Complete any vendor prompts. No restart or uninstall is performed by the utility.'
        $start = @{ FilePath = $command.FilePath; PassThru = $true; WorkingDirectory = [IO.Path]::GetDirectoryName($Configuration.InstallerPath) }
        if ($command.Arguments) { $start.ArgumentList = $command.Arguments }
        $process = Start-Process @start
        $launched = [DateTime]::UtcNow
        Write-UemRunJson -Path (Join-Path $RunDirectory 'process-start.json') -Value ([pscustomobject]@{
            RootPid = $process.Id; StartedUtc = $launched.ToString('o'); Command = $command
        })
        $rootRecord = [pscustomobject]@{ ProcessId = $process.Id; ParentProcessId = 0; CreationDate = $process.StartTime; IsRoot = $true }
        $processes[$process.Id] = $rootRecord
        $lastActivity = [DateTime]::UtcNow
        $exitCode = $null
        $awaiting = $false
        while ($true) {
            & $checkStop
            if (([DateTime]::UtcNow - $launched).TotalSeconds -ge $Configuration.TimeoutSeconds) {
                throw [TimeoutException]::new('Observation timed out. Installation may still be running; no processes were terminated. Inspect vendor results before retrying.')
            }
            foreach ($id in $subscriptions) {
                foreach ($event in @(Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue)) {
                    $lastActivity = [DateTime]::UtcNow
                    if ($event.SourceEventArgs -is [IO.ErrorEventArgs]) {
                        $issues.Add("File watcher error: $($event.SourceEventArgs.GetException().Message)")
                    }
                    else {
                        $touches[$event.SourceEventArgs.FullPath] = $true
                        if ($touches.Count -gt 30000) { throw 'More than 30,000 file-event paths observed. Narrow the discovery scope.' }
                    }
                    Remove-Event -EventIdentifier $event.EventIdentifier
                }
            }
            $live = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, CreationDate -ErrorAction Stop)
            $found = $true
            while ($found) {
                $found = $false
                foreach ($item in $live) {
                    if ($processes.ContainsKey([int]$item.ProcessId) -or -not $processes.ContainsKey([int]$item.ParentProcessId)) { continue }
                    $parent = $processes[[int]$item.ParentProcessId]
                    $liveParent = @($live | Where-Object { $_.ProcessId -eq $parent.ProcessId -and $_.CreationDate -eq $parent.CreationDate })
                    if ($item.CreationDate -lt $parent.CreationDate -or ($parent.ProcessId -ne $process.Id -and $liveParent.Count -eq 0)) { continue }
                    $processes[[int]$item.ProcessId] = [pscustomobject]@{ ProcessId = $item.ProcessId; ParentProcessId = $item.ParentProcessId; CreationDate = $item.CreationDate; IsRoot = $false }
                    $found = $true
                }
            }
            $active = @($live | Where-Object { $processes.ContainsKey([int]$_.ProcessId) -and $processes[[int]$_.ProcessId].CreationDate -eq $_.CreationDate })
            $process.Refresh()
            if ($process.HasExited -and $null -eq $exitCode) {
                $process.WaitForExit()
                $exitCode = $process.ExitCode
                Write-UemRunJson -Path (Join-Path $RunDirectory 'process-result.json') -Value ([pscustomobject]@{
                    RootPid = $process.Id; ExitCode = $exitCode; Command = $command
                })
                if ($exitCode -notin @($Configuration.SuccessCodes)) { throw "Installer exit code $exitCode is not an approved success code. Installation outcome is unconfirmed; inspect vendor diagnostics." }
                if ($exitCode -in @(3010, 1641)) { $issues.Add("Installer reported reboot status $exitCode. Restart was not performed by the utility; validation is incomplete.") }
            }
            if (-not $process.HasExited -or $active.Count) { $lastActivity = [DateTime]::UtcNow }
            Write-UemRunJson -Path (Join-Path $RunDirectory 'tracked-processes.json') -Value @($processes.Values)
            if ($process.HasExited -and $active.Count -eq 0 -and ([DateTime]::UtcNow - $lastActivity).TotalSeconds -ge $Configuration.SettleSeconds) {
                if (-not $awaiting) {
                    & $OnProgress 'AwaitingConfirmation' "Tracked processes exited (code $exitCode) and the settling interval passed. Service handoffs cannot be proven complete. Confirm the application finished installing, then choose Analyze."
                    $awaiting = $true
                }
                if ((& $GetControl) -eq 'Confirm') { break }
            }
            elseif ($awaiting) {
                & $OnProgress 'Running' 'New executable activity observed. Waiting for the approved scope to settle again.'
                $awaiting = $false
            }
            Start-Sleep -Milliseconds 1000
        }
        & $OnProgress 'Analyzing' 'Capturing final state and preparing copyable UEM settings.'
        $after = Get-UemDiscoverySnapshot -Roots $Configuration.Roots -IncludeCurrentUser:($Configuration.Context -eq 'CurrentUser') -Issues $issues -CheckStop $checkStop
        $changedDuringCapture = $false
        foreach ($id in $subscriptions) {
            foreach ($event in @(Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue)) {
                if ($event.SourceEventArgs -is [IO.ErrorEventArgs]) {
                    $issues.Add("File watcher error during final collection: $($event.SourceEventArgs.GetException().Message)")
                }
                else {
                    $touches[$event.SourceEventArgs.FullPath] = $true
                    $changedDuringCapture = $true
                }
                Remove-Event -EventIdentifier $event.EventIdentifier
            }
        }
        if ($changedDuringCapture) { $issues.Add('Executable activity continued during final capture. The snapshot may be inconsistent; verify or rerun after installation finishes.') }
        Write-UemRunJson -Path (Join-Path $RunDirectory 'after.json') -Value $after
        $report = Get-UemDiscoveryReport -Before $before -After $after -AppName $Configuration.AppName -TouchedPaths @($touches.Keys) -InstallerPath $Configuration.InstallerPath -Roots $Configuration.Roots
        $report | Add-Member -NotePropertyName Run -NotePropertyValue ([pscustomobject]@{
            Directory = $RunDirectory; Context = $Configuration.Context; ExitCode = $exitCode
            Completion = 'User-confirmed after tracked-process exit and settling; not UEM-validated'
            CollectionIssues = @($issues.ToArray()); FileEventPaths = @($touches.Keys)
            Processes = @($processes.Values)
        })
        if ($issues.Count) {
            foreach ($card in $report.Cards) { $card.Validation += " Collection has $($issues.Count) warning(s); review evidence for skipped paths or incomplete observation." }
        }
        Write-UemRunJson -Path (Join-Path $RunDirectory 'report.json') -Value $report
        $text = @(
            "Application: $($Configuration.AppName)"
            "Completion: $($report.Run.Completion)"
            "Evidence folder: $RunDirectory"
            "Collection warnings: $($issues.Count)"
            ''
        )
        if ($report.Cards.Count -eq 0) { $text += 'No matching changed criteria found. Check scope/name, existing installation state, and vendor results.' }
        foreach ($card in $report.Cards) { $text += @((Format-UemSettingsCard $card), '', '-----', '') }
        $text += @('COLLECTION WARNINGS') + @($issues.ToArray())
        if ($report.SuppressedCandidates.Count) {
            $text += @('', 'SUPPRESSED REGISTRY CANDIDATES') + @($report.SuppressedCandidates | ForEach-Object { "$($_.Target): $($_.Reason)" })
        }
        $text += @('', 'LIMITATIONS') + @($report.Limitations)
        [IO.File]::WriteAllLines((Join-Path $RunDirectory 'UEM-settings.txt'), [string[]]$text, (New-Object Text.UTF8Encoding($false)))
        $report
    }
    finally {
        foreach ($watcher in $watchers) { $watcher.EnableRaisingEvents = $false }
        foreach ($id in $subscriptions) {
            Unregister-Event -SourceIdentifier $id -ErrorAction Continue
            Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue | Remove-Event
        }
        foreach ($watcher in $watchers) { $watcher.Dispose() }
        if ($null -ne $process) { $process.Dispose() }
        Write-UemRunJson -Path (Join-Path $RunDirectory 'collection-issues.json') -Value @($issues.ToArray())
    }
}

Export-ModuleMember -Function Write-UemRunJson, Read-UemRunJson, New-UemRunDirectory, Get-UemInstallCommand, Get-UemDiscoverySnapshot, Get-UemDiscoveryReport, ConvertTo-UemSettingsCard, Format-UemSettingsCard, Invoke-UemWizardRun
