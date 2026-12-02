# UEM Install Criteria

A Windows wizard that installs a supplied EXE/MSI on a test device, compares
local evidence, and proposes Workspace ONE UEM **When to Call Install Complete**
settings.

## Start here

For a single-executable deployment, run **`UemInstallCriteria.exe`**.
To run from source instead, double-click **`Start-UemInstallCriteria.cmd`**.

1. Browse to a trusted installer, enter the installed app's name and any
   vendor-supported installation arguments.
2. Review the command, context, and prefilled discovery folders. Confirm consent.
3. Let installation run, complete any vendor prompts, and confirm
   **Installation finished - analyze** when ready.
4. Review the proposed UEM settings card and choose **Copy UEM settings**.

Choose an output folder in the wizard, or keep the default. The utility creates
a unique run directory and manages all output filenames automatically. The
default evidence location is:

```text
%LOCALAPPDATA%\UemInstallCriteria\Runs\<timestamp>-<app>-<unique-id>
```

Use **Open results folder**, **Export settings**, and **Show evidence / warnings**
from the wizard. All candidates are available in the results dropdown.
Display order groups types; it does not rank recommendation strength.
New reports use schema version 3 and `TypeOrder` instead of `Rank`; CLI
commands and parameters are unchanged.

## Important boundaries

Use a designated test device: the wizard really runs the installer after
consent. It does not uninstall an existing app, delete profiles, terminate
installers, restore the device, or configure UEM.

It discovers EXEs in selected folders and reads uninstall registrations;
it does not search arbitrary registry keys/values. Process/quiet-period
observation cannot prove service-handoff completion, so admin confirmation
is required. Proposed settings still need testing through the UEM agent.

Allowed detection families are file, registry, and MSI product-code criteria.
Numeric uninstall `DisplayVersion` values can produce a Registry Exists
version comparison, avoiding key-exists-only false positives on upgrades.
Automatic recommendations currently cover existence, not nonexistence.

Requires Windows PowerShell 5.1 and permission to run scripts under your
organization's policy. Machine-wide tests request same-account administrator
elevation when needed. EXE silent/scope switches must come from the vendor.

## Single-executable distribution

The generated `UemInstallCriteria.exe` contains the wizard, worker, and
required modules. Build or refresh it from the project folder with:

```powershell
powershell.exe -NoProfile -File .\Build-Executable.ps1
```

Distribute only `UemInstallCriteria.exe` to run the wizard; no launcher,
PowerShell scripts, or modules need to accompany it. It uses Windows
PowerShell 5.1 and Windows components already required by the wizard, and
extracts hash-checked runtime files under
`%LOCALAPPDATA%\UemInstallCriteria\Runtime`. This cache is separate from the
configurable evidence output folder. The source remains modular, and the
advanced CLI remains separate. The executable is unsigned; hash checks do
not authenticate its publisher, so follow organizational application-control
and signing policies.

Building requires the `ps2exe` PowerShell module; it is not required on
devices that run the generated executable.

## Technical details and advanced usage

The [technical and usage guide](TECHNICAL-GUIDE.md) explains every background
check, output file, UEM field mapping, limitation, and troubleshooting step.
It also documents the existing `Inspect`, `Snapshot`, and `Compare` CLI for
advanced/manual workflows.

## Tests

```powershell
powershell.exe -NoProfile -File .\tests\Run-Tests.ps1
pwsh.exe -NoProfile -File .\tests\Run-Tests.ps1
powershell.exe -NoProfile -STA -File .\Start-UemInstallCriteria.ps1 -SmokeTest
powershell.exe -NoProfile -File .\Build-Executable.ps1
.\UemInstallCriteria.exe -end -SmokeTest
```

Tests use synthetic evidence, mocked registry collection, and short-lived
fixture processes; no real application is installed or inventoried.
