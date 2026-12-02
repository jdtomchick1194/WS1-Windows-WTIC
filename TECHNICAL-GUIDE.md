# UEM Install Criteria: Technical and Usage Guide

## 1. Purpose and current capabilities

UEM Install Criteria helps an administrator select **When to Call Install
Complete (WTIC)** settings for Windows applications deployed through
Workspace ONE UEM.

The primary interface is now a **four-step Windows wizard**. It creates its
own evidence folder, inspects the chosen package, runs the confirmed installer,
observes scoped executable activity and polled installer descendants, captures
before/after state, and presents **copyable UEM settings cards**.

Recommendations are local observations, not proof that the app is healthy or
that UEM will evaluate the condition correctly. The utility never changes UEM.

| Capability | Status |
| --- | --- |
| Browse to a local EXE/MSI and inspect metadata/signature | Implemented |
| Automatically create run folders and readable reports | Implemented |
| Run installation after command review and explicit consent | Implemented |
| Discover executable files in approved folders | Implemented |
| Watch executable file events and poll installer descendants | Implemented, with attribution limitations |
| Capture machine/current-user uninstall registrations | Implemented |
| Require admin confirmation before final analysis | Implemented |
| Show file, registry, and MSI product-code settings cards | Implemented |
| Copy settings, export readable settings, open evidence folder | Implemented |
| Discover arbitrary vendor registry keys/values | Not implemented |
| Recommend File Does Not Exist or Registry Does Not Exist | Not implemented |
| Generate version comparisons for uninstall `DisplayVersion` values | Implemented when numeric/comparable |
| Discover arbitrary vendor registry values | Not implemented |
| Run as SYSTEM or impersonate another user | Not implemented |
| Validate through the UEM agent or import settings into UEM | Not implemented |
| Automatically uninstall, roll back, or restore profiles | Not implemented |

The allowed detection families are File Exists/Does Not Exist, Registry
Exists/Does Not Exist, and MSI product-code detection. Current recommendations
cover the positive forms only. MSI cards use **App Exists (MSI product code)**;
general application-inventory detection is not generated.

## 2. Quick start: the wizard

### Runtime dependencies

**No third-party packages, PowerShell Gallery modules, SDKs, or separate
application installation are required on a device running the compiled
executable. The utility uses Windows components, which must be available and
permitted by device policy.

| Dependency | Required for | Details |
| --- | --- | --- |
| Windows with an interactive desktop | Wizard | Intended for Windows desktop test devices. The GUI is not a headless, service, Server Core, Linux, or macOS interface. Other Windows editions/configurations have not been independently certified. |
| **Windows PowerShell 5.1** engine and its **.NET Framework** runtime | Compiled EXE and source wizard | The EXE hosts the Windows PowerShell engine; the source `.cmd` launcher invokes `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`. The `v1.0` directory name is standard and does not mean PowerShell 1.0. PowerShell 7 alone is not a replacement for this runtime. Requires `System.Windows.Forms`, `System.Drawing`, and standard file, registry, security, and event APIs. A modern .NET runtime or SDK alone is not a replacement. |
| Command Prompt (`cmd.exe`) | Source `.cmd` launcher only | Not required when launching `UemInstallCriteria.exe`. |
| Built-in PowerShell commands/modules | Collection and execution | Uses commands including `Get-AuthenticodeSignature`, `Get-FileHash`, `Get-CimInstance` from `CimCmdlets`, `Start-Process`, and `Register-ObjectEvent`. No non-Windows module is imported. |
| Local **WMI/CIM**, including `Win32_Process` | Process observation | The local Windows Management Instrumentation infrastructure must be available and accessible. The engine polls local process identities; it does not require remote WinRM configuration. |
| **Windows Installer COM API** and `msiexec.exe` | MSI inspection/installation only | Uses `WindowsInstaller.Installer` to read MSI properties and `%SystemRoot%\System32\msiexec.exe` to install MSI packages. These are not used to inspect an EXE's version resources. |
| Organizational application-control and signing policy | Launch and installation | The source launcher does not bypass PowerShell execution policy. The compiled EXE is unsigned by default and may be governed differently by AppLocker, WDAC, endpoint protection, or organizational policy; do not assume `.ps1` execution policy controls it. Obtain required review/signing approval before distribution. The selected installer must also be permitted. |
| Read access to the project/package/scope and write access to the chosen output folder | Evidence collection | The account needs to read the utility files and installer, inspect the selected scope, and create/write the chosen output folder. The default is `%LOCALAPPDATA%\UemInstallCriteria\Runs`; the wizard lets you choose another folder for each run. Space requirements vary with inventory size and vendor logs. |
| Same-account administrator elevation | Machine-wide test only | Not required just to open the wizard. Machine-wide mode requests UAC elevation when needed; using another account's credentials is rejected. Current-account installation still depends on the vendor package's privilege requirements. |
| Vendor package prerequisites and connectivity | Depends on the chosen app | Supply any runtime, network/proxy access, licensing, or installation arguments required by that application. Online bootstrappers may need Internet access. Windows signature trust/revocation checks may also use the network. The utility has no mandatory cloud backend or upload service. |

### Source-based distribution: keep all five files together

> **IMPORTANT:** Copy all five files below into the **same folder** on the
> destination device when running the source version. Copying only the `.cmd`
> launcher is not sufficient. Preserve the filenames; the launcher and
> scripts locate their dependencies relative to that folder.

| Required file | Purpose |
| --- | --- |
| **`Start-UemInstallCriteria.cmd`** | Double-click entry point; launches the wizard |
| **`Start-UemInstallCriteria.ps1`** | Wizard interface |
| **`Invoke-UemWizardWorker.ps1`** | Background installation/observation worker |
| **`UemWizard.psm1`** | Discovery, process observation, and UEM settings cards |
| **`UemInstallCriteria.psm1`** | Shared installer inspection and comparison logic |

`Invoke-UemInstallCriteria.ps1` is additionally needed for the advanced CLI.
The README, this guide, and `tests\` are useful but not required to launch
the source wizard. No installer is bundled.

### Single-executable distribution

```powershell
powershell.exe -NoProfile -File .\Build-Executable.ps1
```

The build produces `UemInstallCriteria.exe`, which contains the wizard,
background worker, and both modules. Distribute this one `.exe` to run the
wizard; the `.cmd` launcher, generated `.ps1`, and four wizard source files
do not need to accompany it. The advanced CLI remains separate and requires
`Invoke-UemInstallCriteria.ps1` and `UemInstallCriteria.psm1`.

The EXE extracts its embedded files to a hash-keyed runtime folder under
`%LOCALAPPDATA%\UemInstallCriteria\Runtime`, then checks their SHA-256 values
before use. This cache is separate from the configurable evidence/report
output folder. The checks detect corruption but do not authenticate the
publisher. The output is unsigned; follow organization signing and
application-control requirements.

Building requires the `ps2exe` PowerShell module (tested with version 1.0.17);
it is a build-time dependency only and is not required on target devices. To
install it when needed:

```powershell
Install-Module ps2exe -Scope CurrentUser
```

The repository continues to keep the implementation modular. Rebuild the
EXE after changing any bundled source; the generated executable is the
distribution artifact, not the editable source of truth.

**Not required on target devices:** PowerShell 7, Python, Node.js, Git,
Visual Studio, a .NET SDK, the ps2exe module,
the Workspace ONE UEM console/agent, UEM credentials, or UEM API access.
The actual UEM agent/environment is required later to validate the proposed
settings against a real deployment.

### Preparation

Use a designated Windows test device, preferably a disposable VM with a
checkpoint. Save work and close the target application. Avoid unrelated
installation/update activity.

Windows PowerShell 5.1 and Windows Forms are used by the launcher and worker.
No extra PowerShell modules are required. The engine is also tested in
PowerShell 7. Follow organizational script-signing/execution policy; the
launcher does not bypass execution policy.

The utility does not uninstall an existing app before a test. Use a clean
baseline or an approved manual uninstall when appropriate. An unchanged
existing installation can legitimately produce no candidates.

### Step 1: Launch and select the package

For the one-file executable, run:

```text
C:\Users\jtomchick\Projects\UemInstallCriteria\UemInstallCriteria.exe
```

For the source-based wizard, double-click:

```text
C:\Users\jtomchick\Projects\UemInstallCriteria\Start-UemInstallCriteria.cmd
```

The generated PowerShell bundle can also be run directly for diagnostics:

```powershell
powershell.exe -NoProfile -File .\UemInstallCriteria-Standalone.ps1
```

Or launch the source wizard directly:

```powershell
Set-Location 'C:\Users\jtomchick\Projects\UemInstallCriteria'
powershell.exe -NoProfile -STA -File .\Start-UemInstallCriteria.ps1
```

Choose **Browse**, then select a trusted local EXE or MSI.

Review the signature, publisher, and package metadata. Enter the **installed
application name**, such as `Google Chrome`, not `Setup` or `Google Updater`.
The wizard suggests a name only when the package's ProductName does not look
like an installer/updater name. Review the suggestion.

Enter vendor-supported installation arguments. EXE switches are not guessed.
Blank EXE arguments may show the vendor installer UI.

For MSI packages the default additional argument is `/qn`; the engine adds
the package operation, verbose MSI logging, `/norestart`, and
`REBOOT=ReallySuppress`. Do not add a different package operation or restart
control. Package-specific MSI properties may be supplied.

### Step 2: Review the test and consent

Choose one context:

| Choice | Behavior |
| --- | --- |
| Machine-wide | Worker requires administrator rights; a UAC prompt appears if elevation is needed. Default discovery roots are the existing Program Files folders. |
| Current Windows account | Worker inherits the wizard's privileges. Default discovery root is this account's LocalAppData; HKCU registrations are included. |

**Context is not an installer switch.** The vendor command still determines
where the app installs. Elevating the worker does not make an arbitrary EXE
install machine-wide.

The worker must run as the same Windows account that reviewed the package.
Elevation using another account's credentials is rejected before collection
or installation. Current-account mode does not de-elevate an already elevated
wizard. Neither mode emulates the UEM agent's SYSTEM context.

Discovery folders are prefilled. Normally leave them alone; add or replace
them only if the app installs elsewhere. Each must be an existing absolute
folder, one per line. Whole-drive roots are rejected. Subfolders created by
installation are discovered during final collection.

Review the timeout and accepted installer exit codes:

- Default observation timeout: **20 minutes**, adjustable from 1 to 120.
- Default EXE accepted exit code: **0**.
- Default MSI accepted codes: **0, 3010, 1641**. Reboot codes are explicitly
  reported as warnings, not treated as complete post-reboot validation.

Change accepted codes only when supported by the vendor. A successful code
does not prove the target application was installed.

Choose an **Evidence and report output folder** or keep the default
`%LOCALAPPDATA%\UemInstallCriteria\Runs`. Use **Choose folder...** to select a
writable destination; the utility creates a unique timestamped app subfolder.
You do not create the individual run directory or name output files. This
destination choice applies to the current run.

Read the exact command, account, and output destination; select both
consent/trust checkboxes, and choose **Install and observe**. A final
confirmation appears before launch.

EXE installers can restart Windows if their behavior/arguments allow it.
The utility itself does not request a restart or force-close applications.

### Step 3: Complete installation and confirm analysis

The progress page shows inspection, baseline collection, installation, and
analysis status, plus the full run-folder path.

Complete any vendor prompts. Once tracked processes have exited and the
selected executable scope has been quiet for 15 seconds, the wizard enables
**Installation finished - analyze**.

Confirm that the actual app has finished installing before selecting it.
The quiet period and process exit do not prove that work handed to a service
or scheduled task has completed.

If an installer leaves a long-lived application child process running, the
wizard may continue waiting. Close that application normally after confirming
installation is finished, or stop observation and investigate. The wizard
does not kill it to force a result.

**Stop observation** stops collection, not installation. Leave the wizard
open while the worker cleans up. An installer may still be running afterward;
inspect vendor results before attempting another install. Closing the wizard
is blocked while observation is active.

The timeout includes waiting for completion confirmation after launch.
On timeout or an unapproved exit code, the wizard reports failure/uncertainty
and does not present successful-looking settings.

### Step 4: Apply the proposed settings

Cards are labeled **Candidate 1**, **Candidate 2**, and so on for navigation.
The first card is not the strongest recommendation. Results are grouped by
type and sorted alphabetically by target, not scored for detection quality.
Review each candidate's evidence and caveats; candidates are not combined
into an AND/OR rule.

To choose a detector, confirm that it identifies the actual app rather than a
helper, enforces the intended version, stays appropriate across updates, and
was false before installation and true afterward. These are administrator
validation checks, not an automated confidence score. A file criterion is
not inherently stronger than an MSI product code or registry criterion.

Each card provides the relevant UEM-style fields:

| Family | Fields shown |
| --- | --- |
| File Exists | Directory path, filename, and minimum version when numeric |
| Registry Exists | Hive, logical key path, registry view, and numeric `DisplayVersion` comparison when available |
| MSI product code | App Exists criterion and ProductCode |

Example from the earlier Chrome experiment:

```text
When to Call Install Complete: Defining Criteria
Criteria type: File Exists
Path: C:\Program Files\Google\Chrome\Application
File name: chrome.exe
Version comparison: Greater than or equal to
Version: 158.0.8127.89
```

That version is historical test evidence, not a hardcoded requirement for
future Chrome deployments.

For an existing Notepad++ installation upgraded from `8.7.9.1` to `8.9.9.1`,
the Registry Exists card should target the uninstall key's **DisplayVersion**
value with **Version >= 8.9.9.1**. Checking only the existing
`...\Uninstall\Notepad++` key would also match the older version.

Do not assume `...\Uninstall\Notepad++\<GUID>` exists. MSI uninstall
registrations commonly use a GUID as a direct subkey of `...\Uninstall`;
they are not generally nested under an EXE installer's named `Notepad++` key.
Use the exact hive, view, key, and value observed on the test device. A GUID
key can be used as an MSI product-code criterion only when Windows Installer
registration evidence confirms that it is the product code.

Use:

- **Copy UEM settings** to copy the selected card, rationale, and caveats.
- **Open results folder** to open the saved evidence in Explorer.
- **Export settings** to save a readable text report containing all cards,
  warnings, and limitations; it does not export the full inventory JSON.
- **Show evidence / warnings** to inspect the structured report.

In the UEM app's deployment options, select the corresponding WTIC criterion
and enter the proposed settings. Console labels vary by version; these cards
are an entry guide, not a UEM import format.

For registry criteria, select the correct 32-/64-bit registry view. Do not
both insert `WOW6432Node` manually and enable automatic redirection without
understanding the console's behavior. HKCU must be evaluated for the intended
user. For uninstall registrations with numeric `DisplayVersion`, the wizard
includes a value-version comparison so older versions do not pass merely
because the uninstall key exists. See the Notepad++ example below.

Validate the proposed condition through the real UEM agent:

| State | Expected result |
| --- | --- |
| Before installation | Does not falsely report the intended app/version installed |
| After successful install | Reports the intended app/version present |
| After update | Behaves according to the deployment's minimum/exact-version requirement |
| After uninstall | Does not falsely report the app still installed |

The wizard does not perform those UEM lifecycle tests automatically.

## 3. Where files land

The wizard's **Evidence and report output folder** setting chooses the parent
directory for the current run. By default it is:

```text
%LOCALAPPDATA%\UemInstallCriteria\Runs
```

Use **Choose folder...** to save under another existing or newly created
destination. For example, an administrator could select an approved local
data drive. The utility creates a unique child folder under the chosen parent:

```text
<chosen-output-folder>\<timestamp>-<safe-app-name>-<unique-id>
```

The progress and results pages display the full run path. The selection applies
to that run; the default resets to LocalAppData the next time the wizard starts.
Choose a destination writable by the worker account (including after UAC
elevation), with enough free space for inventory and any MSI log. An elevated
worker may not have the same access to mapped network drives as the interactive
session; verify remote destinations are available before starting. The
project's `.gitignore` does not govern output outside the project folder.

| File | Contents |
| --- | --- |
| `configuration.json` | App name, installer path/hash/arguments, selected roots/context, account SID, timeout, accepted codes, consent |
| `installer.json` | Static package metadata, signature status, SHA256 |
| `before.json` / `after.json` | Executable metadata and uninstall registrations before/after installation |
| `process-start.json` | Launched root PID, command, launch time |
| `tracked-processes.json` | Most recently persisted set of observed installer-tree process identities |
| `process-result.json` | Root PID, command, exit code when observed |
| `collection-issues.json` | Collection warnings, including on errors after collection starts |
| `report.json` | Candidates, UEM cards, warnings, file-event paths, tracked processes, limitations |
| `UEM-settings.txt` | Readable settings cards with warnings and limitations |
| `status.json` | Latest worker phase and message |
| `worker-error.txt` | Worker exception details, if it fails |
| `worker-stdout.txt` / `worker-stderr.txt` | Worker streams when launched without a separate UAC elevation |
| `msi-install.log` | Verbose MSI log when testing an MSI |

Files for later phases will be absent when a run stops early.
JSON status/report writes use a temporary file and atomic replacement;
`.writing` or `.previous` files may remain if a write fails or the worker
is interrupted. The worker does not auto-resume after a restart.

Run folders are retained; there is no automatic cleanup policy. Review and
remove individual old run folders when no longer needed, after confirming
that their workers/installers are no longer active.

## 4. Architecture and background work

| Component | Responsibility |
| --- | --- |
| `Build-Executable.ps1` | Builds the one-file Windows EXE using the build-time `ps2exe` module |
| `Build-Standalone.ps1` | Generates the intermediate single-file PowerShell bundle from modular source |
| `UemInstallCriteria.exe` | One-file wizard distribution; extracts and verifies embedded runtime files |
| `UemInstallCriteria-Standalone.ps1` | Intermediate self-contained wizard bundle used by the EXE build |
| `Start-UemInstallCriteria.cmd` | Launch Windows PowerShell in STA mode without execution-policy bypass |
| `Start-UemInstallCriteria.ps1` | Windows Forms wizard, consent, run creation, worker launch, progress polling, copy/export actions |
| `Invoke-UemWizardWorker.ps1` | Read configuration, run the engine, publish progress/failure status |
| `UemWizard.psm1` | Scoped discovery, executable watchers, process polling, install command, reports/cards |
| `UemInstallCriteria.psm1` | Static inspection, explicit-path snapshots, shared comparison |
| `Invoke-UemInstallCriteria.ps1` | Existing advanced CLI: Inspect, Snapshot, Compare |
| `tests\Run-Tests.ps1` / `tests\Run-WizardTests.ps1` | Synthetic regression and observation-engine tests |

The worker is a separate process, keeping long scans/installations off the UI
thread. The UI polls status once a second. Initial package inspection after
Browse runs in the UI and can briefly block it while hashing or checking trust.

### Package inspection

For an EXE or MSI, the utility records SHA256 and Windows Authenticode
status/signer. EXEs provide version-resource ProductName, ProductVersion,
FileVersion, CompanyName, and OriginalFilename.

MSIs are opened read-only using the Windows Installer COM API. The utility
reads ProductName, ProductVersion, ProductCode, UpgradeCode, and Manufacturer
from the `Property` table. Inspection does not execute the package, extract
EXE payloads, or download application content.

Signature status is displayed, not enforced through a publisher allowlist.
The admin must explicitly trust the chosen installer. Before baseline/launch,
the worker recomputes its SHA256 and refuses a package that changed after
review. This is not a sandbox or a guarantee against malicious installers.

### Baseline and final executable discovery

The wizard walks selected folders recursively and inspects `.exe` files.
It records path, file version, ProductName, length, and UTC last-write time.
Unlike the original explicit-path CLI snapshot, wizard discovery does **not**
hash every executable. This avoids reading the entire content of every app
binary during broad folder scans.

Whole-drive roots are rejected. Linked/reparse folders and executables are
skipped and recorded as warnings. Inaccessible/disappearing folders/files
produce explicit warnings where handled; unexpected errors fail the run.
Safety limits stop discovery above 100,000 folders or 30,000 executables.

Snapshots are sequential reads, not atomic system images. Metadata-only
comparison can miss modifications that preserve the recorded metadata and
escape file-event observation.

### Registry collection

Both interfaces enumerate immediate application subkeys under:

```text
HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall
```

Current-account wizard mode, or CLI `-IncludeCurrentUser`, also includes:

```text
HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall
```

Both registry views are opened explicitly on 64-bit Windows; only Registry32
is used on 32-bit Windows. Entries with blank DisplayName are skipped.
Collected fields are hive, view, key path/name, DisplayName, DisplayVersion,
Publisher, InstallLocation, and whether WindowsInstaller equals `1`.

All qualifying registrations in those hives are captured. The app-name filter
is applied later; collection is not restricted to the named app.

There is **no full-registry snapshot or continuous registry watcher**.
Vendor keys outside these uninstall locations are not discovered.

### Installer launch and observation

The installer is launched directly without a command shell. MSI execution
uses `msiexec.exe` with the selected package and logging/restart controls.
The working directory is the installer's parent folder.

Before launch, `FileSystemWatcher` subscriptions begin for `.exe` names,
renames/deletions, sizes, and last-write activity under the selected roots.
Events contribute touched paths and a quiet-period timer, not proof that the
installer caused each change. Watcher errors and activity during final capture
are reported. Observation stops if touched-path storage exceeds 30,000 entries.

While running, the engine polls `Win32_Process` for PID, parent PID, and
creation time, approximately once per second. It tracks descendants it can
observe, rather than considering every process with a familiar executable
name part of the install. It does not collect arbitrary process command lines.

Short-lived descendants can be missed. Work handed to an existing updater
service, Windows Installer service, or scheduled task cannot reliably be
attributed by parent-process polling. A zero exit code may mean only that an
updater installed.

After tracked processes exit and 15 seconds of executable quiet, the engine
asks the admin to confirm completion. New activity revokes that readiness.
An active timeout, stop request, or unapproved exit code reports uncertainty
without terminating installer processes or claiming installation success.

The timeout starts after launch; baseline/final discovery time is additional.
Broad or busy roots can take longer and delay readiness.

### Candidate generation and neutral type ordering

Before/after data must use the same schema, machine, SID, user-registry option,
and comparable file sets. Shared validation checks required fields and
duplicates; it is not a signed evidence-integrity mechanism.

For discovery, the engine compares selected surviving EXEs against baseline,
treating newly discovered paths as absent before installation. It includes
changes in version, length, last-write time, or observed executable events.
It filters candidates using the application name against normalized paths
and ProductName, removing punctuation/spaces and ignoring case.

It excludes the supplied installer, common temporary/cache/installer/updater
subfolders relative to the selected root, and known helper filenames such as
setup, uninstall, update, and crashpad handlers. Explicitly choosing a nested
folder changes that relative boundary. Filtering is heuristic and can miss
valid artifacts or retain unrelated helpers.

Registrations use a literal, case-insensitive substring match against
DisplayName. New registrations or changes to DisplayName, DisplayVersion,
Publisher, InstallLocation, or WindowsInstaller can produce a candidate.
A Windows Installer flag plus a GUID-shaped subkey name yields an MSI
product-code candidate; other matches yield Registry Exists.

`TypeOrder` is **display grouping only**: File = 1, MSI product code = 2,
Registry = 3. Candidates are sorted by TypeOrder, then alphabetically by
Target in both the wizard and CLI. The previous preference for shorter
wizard file paths has been removed. No type or path is labeled strongest.

Multiple candidates can share TypeOrder, and absent types leave gaps.
Values 1 and 3 mean file and registry candidates were found without an MSI
product-code candidate. The wizard's sequential Candidate labels are separate
from these type groups.

**Report JSON compatibility:** New comparison reports use `SchemaVersion: 3`,
replace candidate `Rank` with `TypeOrder`, and include an `Ordering` explanation.
Consumers that previously read `Rank` must update to `TypeOrder` for grouping,
not use it as a quality score. Reports also include
`SuppressedCandidates` for registry keys unsafe to recommend using key
existence alone. Existing saved reports are not rewritten.
Installer-inspection and snapshot JSON remain schema version 1; CLI modes
and parameters are unchanged.

Copied cards and exported settings explicitly state that candidate order does
not indicate recommendation strength. Choosing a detector still requires app
identity, version, update-stability, and before/after validation in UEM.

Numeric file versions produce `Greater than or equal to`. Non-numeric versions
produce existence-only suggestions. Hashes or metadata are evidence, not
proposed hash-based UEM checks.

An uninstall key may already have been true at baseline. When its comparable
numeric `DisplayVersion` advances, the report uses a Registry Exists
version-value condition instead. If the key existed but its version did not
advance or is not comparable, it is listed under `SuppressedCandidates`
rather than presented as a key-exists recommendation. A file touched during
installation may also already satisfy the proposed condition. Review the
evidence before relying on any generated setting to enforce a new version.

Unchanged artifacts produce no candidates unless an executable event was
observed. Deleted artifacts do not generate nonexistence criteria. No
application-inventory detector is generated beyond MSI product codes.

## 5. Advanced CLI usage remains available

These commands retain the original explicit-path behavior. Unlike the
wizard, they do not launch installation, discover paths, or manage directories.
Create the destination directory yourself and use new output names.

```powershell
Set-Location 'C:\Users\jtomchick\Projects\UemInstallCriteria'
$run = Join-Path $PWD ('artifacts\manual-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $run -ErrorAction Stop | Out-Null

.\Invoke-UemInstallCriteria.ps1 -Mode Inspect `
    -InstallerPath 'C:\Packages\ChromeSetup.exe' `
    -OutputPath (Join-Path $run 'installer.json')

$paths = @('C:\Program Files\Google\Chrome\Application\chrome.exe')
.\Invoke-UemInstallCriteria.ps1 -Mode Snapshot -FilePaths $paths `
    -OutputPath (Join-Path $run 'before.json')

# Install manually in the intended context and wait for actual completion.

.\Invoke-UemInstallCriteria.ps1 -Mode Snapshot -FilePaths $paths `
    -OutputPath (Join-Path $run 'after.json')
.\Invoke-UemInstallCriteria.ps1 -Mode Compare `
    -BeforePath (Join-Path $run 'before.json') `
    -AfterPath (Join-Path $run 'after.json') -AppName 'Chrome' `
    -OutputPath (Join-Path $run 'report.json')
```

CLI Snapshot requires explicit absolute EXE paths, including when primarily
investigating MSI/registry criteria. Absent paths are allowed; wildcards are not.
It records SHA256 for existing selected EXEs. Use `-IncludeCurrentUser` on
both snapshots when collecting HKCU.

CLI `-AppName` filters uninstall registrations only, not the explicitly chosen
executables. CLI Compare retains the original structured candidate output
without wizard cards or process-observation data. Output files are not
overwritten.

## 6. Troubleshooting

| Symptom | Action |
| --- | --- |
| Launcher blocked by policy | Follow organizational script-signing/execution procedures; do not bypass policy |
| UAC cancelled or account mismatch | Restart the test with the intended same-account elevation; no installer should have started |
| No matching criteria | Check app name, scope, existing installation state, warnings, and vendor results |
| Too many helpers or unrelated results | Refine the name/scope and confirm the main executable; display order does not establish detector quality |
| Only updater evidence | Verify the package actually targets the app, not just its updater |
| Waiting for completion | Complete prompts, close any app launched by the installer normally, and check vendor progress |
| Timeout or observation stopped | Installer may still run; use saved PID/process evidence and vendor diagnostics before retrying |
| Worker error | Open the displayed results folder; review status/error/collection issue files |
| Collection warnings | Inspect skipped locations and final-capture activity; do not treat incomplete coverage as proof of absence |
| Wrong HKCU or registry-view result | Verify account and registry redirection in the actual UEM evaluation context |
| Copy/export fails | The error is shown; the original readable report remains in the run folder |

## 7. Data handling and boundaries

The wizard intentionally changes the test device by running the supplied
installer after consent. It is not a sandbox. The installer may download
payloads, show UI, create services/tasks, launch apps, or request a restart.
Those are vendor-package actions, not utility cleanup features.

The utility does not read browser profiles, uninstall apps, delete profiles,
force-close apps, restart Windows, roll back installation, call Win32_Product,
or upload evidence. It does read selected executable metadata, uninstall
registrations, and process-tree identity data after consent.

The observation engine does not download the installer. Authenticode checks
may use Windows trust/revocation networking; inspection is not guaranteed
network-free.

Run files can contain account SID, machine name, application inventory,
paths, file metadata, installer arguments, and MSI logs. Arguments/logs can
contain secrets supplied to the vendor installer. Do not put credentials in
arguments if avoidable; review/redact reports before sharing.

Collection errors are surfaced. A failed/interrupted run can leave partial
evidence; do not edit it into a successful-looking report. Start a fresh run
after investigating.

## 8. Validation and remaining work

The original authorized live Chrome experiment established that file and
32-bit uninstall-key evidence can identify machine-wide Chrome, and that an
untagged Google installer can return success without installing the browser.
That historical test used manual orchestration, not the new wizard.

Current automated tests use temporary synthetic executables/JSON/MSI fixtures,
a mocked registry collector, and short-lived synthetic installer/child
processes. They do not install Chrome or inventory real installed apps.
Tests cover discovery, name/exclusion filtering, UEM cards, persistence,
consent/hash checks, process tracking, cancellation, failure codes, and timeout.

```powershell
powershell.exe -NoProfile -File .\tests\Run-Tests.ps1
pwsh.exe -NoProfile -File .\tests\Run-Tests.ps1
powershell.exe -NoProfile -STA -File .\Start-UemInstallCriteria.ps1 -SmokeTest
powershell.exe -NoProfile -File .\Build-Executable.ps1
.\UemInstallCriteria.exe -end -SmokeTest
```

The GUI smoke tests open/close the form with synthetic settings. The EXE smoke
test passes `-SmokeTest` to the bundled wizard. They do not collect app state
or launch an installer. Real vendor installation via
the full wizard, same-account UAC interaction, and actual UEM-agent evaluation
still need designated-device acceptance testing.

Future work includes more reliable service-handoff attribution, scoped vendor
registry/value discovery, carefully justified nonexistence rules, additional
evidence correlation, and better handling of reboot-dependent validation.

## 9. References

- [Deploying Workspace ONE UEM applications to Windows devices](https://techzone.omnissa.com/resource/deploying-workspace-one-uem-applications-windows-devices#multiuser-considerations)
- [Comparison operators in Windows Application Management, KB 87777](https://kb.omnissa.com/s/article/87777) — includes version and registry-value comparisons for Registry Exists.
- [Windows Software Distribution desired-state behavior, KB 85289](https://kb.omnissa.com/s/article/85289)

The source files define current utility behavior. Vendor documentation and
testing in the target UEM environment determine which settings are supported
and appropriate.
