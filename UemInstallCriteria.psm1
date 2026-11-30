Set-StrictMode -Version Latest

function Get-UemInstallerInfo {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $file = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Extension -notin @('.exe', '.msi')) {
        throw 'Provide an EXE or MSI installer file.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName -ErrorAction Stop
    $properties = [ordered]@{}
    if ($file.Extension -eq '.msi') {
        $installer = $null
        $database = $null
        try {
            $installer = New-Object -ComObject WindowsInstaller.Installer
            $database = $installer.OpenDatabase($file.FullName, 0)
            foreach ($name in @('ProductName', 'ProductVersion', 'ProductCode', 'UpgradeCode', 'Manufacturer')) {
                $view = $null
                $record = $null
                try {
                    $view = $database.OpenView("SELECT ``Value`` FROM ``Property`` WHERE ``Property`` = '$name'")
                    [void]$view.Execute()
                    $record = $view.Fetch()
                    $properties[$name] = if ($null -ne $record) { $record.StringData(1) } else { $null }
                }
                finally {
                    if ($null -ne $record) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($record) }
                    if ($null -ne $view) {
                        [void]$view.Close()
                        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view)
                    }
                }
            }
        }
        finally {
            if ($null -ne $database) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($database) }
            if ($null -ne $installer) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer) }
        }
    }
    else {
        $info = $file.VersionInfo
        foreach ($name in @('ProductName', 'ProductVersion', 'FileVersion', 'CompanyName', 'OriginalFilename')) {
            $properties[$name] = $info.$name
        }
    }
    [pscustomobject]@{
        SchemaVersion = 1
        Path = $file.FullName
        Kind = $file.Extension.TrimStart('.').ToUpperInvariant()
        SHA256 = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
        SignatureStatus = $signature.Status.ToString()
        Signer = if ($null -ne $signature.SignerCertificate) { $signature.SignerCertificate.Subject } else { $null }
        Properties = [pscustomobject]$properties
        Limitations = @(
            'Static metadata does not prove installation success or establish installation scope.'
            'EXE metadata may describe a bootstrapper rather than the installed application.'
            'No installer is executed and no network payload is downloaded.'
        )
    }
}

function Get-UemUninstallEntries {
    param([switch]$IncludeCurrentUser)

    $hives = @([Microsoft.Win32.RegistryHive]::LocalMachine)
    if ($IncludeCurrentUser) { $hives += [Microsoft.Win32.RegistryHive]::CurrentUser }
    $views = @([Microsoft.Win32.RegistryView]::Registry32)
    if ([Environment]::Is64BitOperatingSystem) { $views += [Microsoft.Win32.RegistryView]::Registry64 }
    $subPath = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    foreach ($hive in $hives) {
        foreach ($view in $views) {
            $base = $null
            $root = $null
            try {
                $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, $view)
                $root = $base.OpenSubKey($subPath)
                if ($null -eq $root) { continue }
                foreach ($name in $root.GetSubKeyNames()) {
                    $key = $null
                    try {
                        $key = $root.OpenSubKey($name)
                        if ($null -eq $key) { throw "Uninstall key disappeared during collection: $name. Retry the snapshot." }
                        $displayName = $key.GetValue('DisplayName')
                        if ([string]::IsNullOrWhiteSpace([string]$displayName)) { continue }
                        $hiveName = if ($hive -eq [Microsoft.Win32.RegistryHive]::LocalMachine) { 'HKLM' } else { 'HKCU' }
                        [pscustomobject]@{
                            Identity = "$hiveName|$view|$name"
                            Hive = $hiveName
                            View = $view.ToString()
                            KeyPath = "$subPath\$name"
                            KeyName = $name
                            DisplayName = [string]$displayName
                            DisplayVersion = [string]$key.GetValue('DisplayVersion')
                            Publisher = [string]$key.GetValue('Publisher')
                            InstallLocation = [string]$key.GetValue('InstallLocation')
                            WindowsInstaller = ($key.GetValue('WindowsInstaller') -eq 1)
                        }
                    }
                    finally {
                        if ($null -ne $key) { $key.Dispose() }
                    }
                }
            }
            finally {
                if ($null -ne $root) { $root.Dispose() }
                if ($null -ne $base) { $base.Dispose() }
            }
        }
    }
}

function New-UemSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$FilePaths,
        [switch]$IncludeCurrentUser
    )

    $files = @(
        foreach ($path in $FilePaths) {
            if (-not [IO.Path]::IsPathRooted($path) -or [IO.Path]::GetExtension($path) -ne '.exe') {
                throw "Provide explicit absolute EXE paths, without wildcards: $path"
            }
            if ([Management.Automation.WildcardPattern]::ContainsWildcardCharacters($path)) {
                throw "Wildcards are not supported: $path"
            }
            $fullPath = [IO.Path]::GetFullPath($path)
            $exists = Test-Path -LiteralPath $fullPath -PathType Leaf -ErrorAction Stop
            $version = $null
            $hash = $null
            if ($exists) {
                $file = Get-Item -LiteralPath $fullPath -ErrorAction Stop
                $version = $file.VersionInfo.FileVersion
                $hash = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256 -ErrorAction Stop).Hash
            }
            [pscustomobject]@{ Path = $fullPath; Exists = $exists; FileVersion = $version; SHA256 = $hash }
        }
    )
    [pscustomobject]@{
        SchemaVersion = 1
        CapturedAtUtc = [DateTime]::UtcNow.ToString('o')
        ComputerName = [Environment]::MachineName
        UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        IncludeCurrentUser = [bool]$IncludeCurrentUser
        Files = $files
        UninstallEntries = @(Get-UemUninstallEntries -IncludeCurrentUser:$IncludeCurrentUser)
    }
}

function Assert-UemSnapshot {
    param([Parameter(Mandatory)]$Snapshot)
    foreach ($name in @('SchemaVersion', 'ComputerName', 'UserSid', 'IncludeCurrentUser', 'Files', 'UninstallEntries')) {
        if ($null -eq $Snapshot.PSObject.Properties[$name]) { throw "Snapshot is missing $name." }
    }
    if ($Snapshot.SchemaVersion -ne 1) { throw 'Unsupported snapshot schema version.' }
    foreach ($file in @($Snapshot.Files)) {
        foreach ($name in @('Path', 'Exists', 'FileVersion', 'SHA256')) {
            if ($null -eq $file -or $null -eq $file.PSObject.Properties[$name]) { throw "Snapshot file is missing $name." }
        }
        if ($file.Exists -isnot [bool] -or [string]::IsNullOrWhiteSpace($file.Path)) { throw 'Invalid snapshot file entry.' }
    }
    foreach ($entry in @($Snapshot.UninstallEntries)) {
        foreach ($name in @('Identity', 'Hive', 'View', 'KeyPath', 'KeyName', 'DisplayName', 'DisplayVersion', 'Publisher', 'InstallLocation', 'WindowsInstaller')) {
            if ($null -eq $entry -or $null -eq $entry.PSObject.Properties[$name]) { throw "Snapshot uninstall entry is missing $name." }
        }
        if ($entry.WindowsInstaller -isnot [bool] -or [string]::IsNullOrWhiteSpace($entry.Identity)) {
            throw 'Invalid snapshot uninstall entry.'
        }
    }
}

function Compare-UemSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Before,
        [Parameter(Mandatory)]$After,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$AppName
    )

    Assert-UemSnapshot $Before
    Assert-UemSnapshot $After
    foreach ($name in @('ComputerName', 'UserSid', 'IncludeCurrentUser')) {
        if ($Before.$name -cne $After.$name) { throw "Snapshots must have matching $name." }
    }
    $beforeFiles = @{}
    foreach ($file in @($Before.Files)) {
        if ($beforeFiles.ContainsKey($file.Path)) { throw "Duplicate file path: $($file.Path)" }
        $beforeFiles[$file.Path] = $file
    }
    $afterPaths = @{}
    foreach ($file in @($After.Files)) {
        if ($afterPaths.ContainsKey($file.Path)) { throw "Duplicate file path: $($file.Path)" }
        $afterPaths[$file.Path] = $true
        if (-not $beforeFiles.ContainsKey($file.Path)) { throw 'Snapshots must cover the same file paths.' }
    }
    if ($beforeFiles.Count -ne $afterPaths.Count) { throw 'Snapshots must cover the same file paths.' }
    $beforeEntries = @{}
    foreach ($entry in @($Before.UninstallEntries)) {
        if ($beforeEntries.ContainsKey($entry.Identity)) { throw "Duplicate uninstall identity: $($entry.Identity)" }
        $beforeEntries[$entry.Identity] = $entry
    }
    $afterEntries = @{}
    $suppressedCandidates = New-Object 'System.Collections.Generic.List[object]'
    $candidates = @(
        foreach ($file in @($After.Files)) {
            $old = $beforeFiles[$file.Path]
            $unchanged = $old.Exists -and $old.SHA256 -eq $file.SHA256 -and $old.FileVersion -eq $file.FileVersion
            foreach ($name in @('Length', 'LastWriteTimeUtc', 'TouchedDuringRun')) {
                if ($null -ne $old.PSObject.Properties[$name] -and $null -ne $file.PSObject.Properties[$name] -and $old.$name -cne $file.$name) {
                    $unchanged = $false
                }
            }
            if (-not $file.Exists -or $unchanged) { continue }
            $parsedVersion = $null
            $hasVersion = [version]::TryParse([string]$file.FileVersion, [ref]$parsedVersion)
            [pscustomobject]@{
                TypeOrder = 1
                Type = 'File'
                Target = $file.Path
                RegistryView = $null
                ObservedVersion = $file.FileVersion
                SuggestedCondition = if ($hasVersion) { "File exists; file version >= $parsedVersion" } else { 'File exists' }
                Change = if ($old.Exists) { 'Changed' } else { 'Added' }
                Evidence = 'Explicitly monitored executable appeared or changed.'
                Caveat = 'Confirm this executable belongs to the target app and that UEM supports the proposed version comparison. A changed file alone does not prove installation completed.'
            }
        }
        foreach ($entry in @($After.UninstallEntries)) {
            if ($afterEntries.ContainsKey($entry.Identity)) { throw "Duplicate uninstall identity: $($entry.Identity)" }
            $afterEntries[$entry.Identity] = $true
            if ($entry.DisplayName.IndexOf($AppName, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            $old = $beforeEntries[$entry.Identity]
            $changed = $null -eq $old
            if ($null -ne $old) {
                foreach ($name in @('DisplayName', 'DisplayVersion', 'Publisher', 'InstallLocation', 'WindowsInstaller')) {
                    if ($old.$name -cne $entry.$name) { $changed = $true }
                }
            }
            if (-not $changed) { continue }
            $isMsi = $entry.WindowsInstaller -and $entry.KeyName -match '^\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}$'
            $version = $null
            $hasVersion = [version]::TryParse([string]$entry.DisplayVersion, [ref]$version)
            $valueName = $null
            $versionComparison = $null
            $versionValue = $null
            if (-not $isMsi -and $hasVersion) {
                if ($null -ne $old) {
                    $previousVersion = $null
                    $hadPreviousVersion = [version]::TryParse([string]$old.DisplayVersion, [ref]$previousVersion)
                    if ($hadPreviousVersion -and $version -le $previousVersion) {
                        $suppressedCandidates.Add([pscustomobject]@{
                            Type = 'Registry'
                            Target = "$($entry.Hive)\$($entry.KeyPath)"
                            Reason = "The key existed before installation and its DisplayVersion did not increase ($($old.DisplayVersion) to $($entry.DisplayVersion)); a key-exists condition could already be true."
                        })
                        continue
                    }
                }
                $valueName = 'DisplayVersion'
                $versionComparison = 'Greater than or equal to'
                $versionValue = $version.ToString()
            }
            elseif (-not $isMsi -and $null -ne $old) {
                $suppressedCandidates.Add([pscustomobject]@{
                    Type = 'Registry'
                    Target = "$($entry.Hive)\$($entry.KeyPath)"
                    Reason = if (-not $hasVersion) {
                        "The key existed before installation and DisplayVersion '$($entry.DisplayVersion)' is not a comparable numeric version; key existence alone cannot detect this install/update."
                    }
                    else {
                        'The key existed before installation and a version-aware condition could not be established.'
                    }
                })
                continue
            }
            [pscustomobject]@{
                TypeOrder = if ($isMsi) { 2 } else { 3 }
                Type = if ($isMsi) { 'MSI product code' } else { 'Registry' }
                Target = if ($isMsi) { $entry.KeyName } else { "$($entry.Hive)\$($entry.KeyPath)" }
                RegistryView = $entry.View
                ValueName = $valueName
                VersionComparison = $versionComparison
                VersionValue = $versionValue
                ObservedVersion = $entry.DisplayVersion
                SuggestedCondition = if ($isMsi) {
                    'App exists using this MSI product code'
                }
                elseif ($hasVersion) {
                    "Registry Exists; DisplayVersion >= $version"
                }
                else {
                    'Registry key exists'
                }
                Change = if ($null -eq $old) { 'Added' } else { 'Changed' }
                Evidence = "Uninstall registration matched '$AppName': $($entry.DisplayName)."
                Caveat = 'Registration can precede completion or remain after uninstall. Confirm app identity, UEM registry-view handling, and evaluation context; HKCU refers to the evaluating user. MSI product codes can change between releases.'
            }
        }
    )
    [pscustomobject]@{
        SchemaVersion = 3
        AppName = $AppName
        Ordering = 'TypeOrder groups candidate types for display; it is not a recommendation-strength or confidence score.'
        Candidates = @($candidates | Sort-Object TypeOrder, Target)
        SuppressedCandidates = @($suppressedCandidates.ToArray())
        Limitations = @(
            'These are proposed criteria, not validated UEM configuration or proof of installation success.'
            'File candidates cover only the explicitly monitored paths; AppName filters uninstall registrations only.'
            'Existing uninstall keys are not recommended using key existence alone; version-aware DisplayVersion checks are used when possible.'
            'Unchanged existing installations produce no candidates. Concurrent changes may be unrelated to the installer.'
            'Test proposed criteria before installation, after installation, after update, and after uninstall in the actual UEM execution context.'
        )
    }
}

Export-ModuleMember -Function Get-UemInstallerInfo, New-UemSnapshot, Compare-UemSnapshot
