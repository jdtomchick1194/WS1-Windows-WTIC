# UEM Install Criteria

A Windows utility that helps administrators identify **When to Call Install Complete (WTIC)** criteria for Windows applications deployed through Workspace ONE UEM.

The guided wizard runs a supplied installer on a test device, observes selected file and process activity, compares before-and-after evidence, and presents copyable UEM settings. It does not configure UEM automatically.

## Get started

Run `Start-UemInstallCriteria.cmd` from the project folder.

1. Select a trusted EXE or MSI installer. Enter the installed app's name and any vendor-documented installation arguments.
2. Review the command, installation context, and discovery folders. Confirm that you authorize the test installation.
3. Complete any installer prompts. When installation is finished, select **Installation finished - analyze**.
4. Review the proposed WTIC settings, then copy or export the settings you want to test in UEM.

Choose an output folder in the wizard, or keep the default. The utility creates
a unique run directory and manages all output filenames automatically. By
default, evidence and reports are saved under:

```text
%LOCALAPPDATA%\UemInstallCriteria\Runs
```

## Requirements

- Windows with an interactive desktop.
- Windows PowerShell 5.1 and Windows Forms.
- Local WMI/CIM access for installer-process observation.
- Windows Installer for MSI inspection and installation.
- Permission to run the project scripts and the selected installer.
- Same-account administrator elevation when testing a machine-wide installation.

No third-party PowerShell modules, PowerShell 7, .NET SDK, Workspace ONE credentials, or UEM API access are required. Follow your organization's script-execution and application-control policies.

## Distributing the wizard

Keep all five files together in the same folder; copying only the launcher will not work:

| File | Purpose |
| --- | --- |
| `Start-UemInstallCriteria.cmd` | Wizard launcher |
| `Start-UemInstallCriteria.ps1` | Windows GUI |
| `Invoke-UemWizardWorker.ps1` | Background installation and observation worker |
| `UemWizard.psm1` | Evidence discovery, process observation, and UEM settings |
| `UemInstallCriteria.psm1` | Installer inspection and comparison logic |

No application installer is bundled.

## What it checks

- EXE/MSI signature and package metadata.
- Executable metadata in the folders selected for the test.
- Machine uninstall registrations, and current-user uninstall registrations in current-user mode.
- Installer process and executable-file activity observed during the test.

Candidate order groups criterion types; it **does not** indicate which setting is strongest. Review the app identity, evidence, and caveats for every candidate.

The utility can propose File Exists, Registry Exists, and MSI product-code criteria. Automatic recommendations for File Does Not Exist, Registry Does Not Exist, arbitrary vendor registry keys/values, and registry-value comparisons are not implemented.

## Important safety and validation notes

**Use a designated test device**, preferably a disposable VM. The wizard runs the installer you choose after you confirm consent; it is not a sandbox and does not roll back changes, uninstall an existing app, delete profiles, or force-close processes.

Service or scheduled-task handoffs may outlive the tracked installer processes. The wizard therefore asks you to confirm installation completion before analysis. Its recommendations are hypotheses, not proof of a healthy installation. Validate the selected WTIC criterion through the Workspace ONE UEM agent before deployment.

The wizard does not upload evidence or change UEM settings. Run artifacts may contain machine/user identifiers, application names, file paths, installer arguments, and vendor logs. Review them before sharing.

## Advanced CLI and documentation

The existing `Invoke-UemInstallCriteria.ps1` CLI remains available with `Inspect`, `Snapshot`, and `Compare` modes for manual workflows.

See [`TECHNICAL-GUIDE.md`](TECHNICAL-GUIDE.md) for detailed dependencies, background checks, evidence-file descriptions, usage, troubleshooting, limitations, and CLI examples.

## Tests

Run the synthetic tests on Windows:

```powershell
powershell.exe -NoProfile -File .\tests\Run-Tests.ps1
pwsh.exe -NoProfile -File .\tests\Run-Tests.ps1
powershell.exe -NoProfile -STA -File .\Start-UemInstallCriteria.ps1 -SmokeTest
```

The tests use synthetic evidence and fixture processes; they do not install a real application or inventory installed apps.
