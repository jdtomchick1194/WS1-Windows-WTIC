#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunDirectory)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'UemWizard.psm1') -Force

try {
    $configuration = Read-UemRunJson -Path (Join-Path $RunDirectory 'configuration.json')
    $progress = {
        param($State, $Message)
        if ($State -eq 'Running' -and [IO.File]::Exists((Join-Path $RunDirectory 'confirm.request'))) {
            [IO.File]::Delete((Join-Path $RunDirectory 'confirm.request'))
        }
        Write-UemRunJson -Path (Join-Path $RunDirectory 'status.json') -Value ([pscustomobject]@{
            State = $State; Message = $Message; UpdatedUtc = [DateTime]::UtcNow.ToString('o')
        })
    }
    $control = {
        if (Test-Path -LiteralPath (Join-Path $RunDirectory 'stop.request')) { return 'Stop' }
        if (Test-Path -LiteralPath (Join-Path $RunDirectory 'confirm.request')) { return 'Confirm' }
        return 'Continue'
    }
    $report = Invoke-UemWizardRun -Configuration $configuration -RunDirectory $RunDirectory -OnProgress $progress -GetControl $control
    & $progress 'Finished' "Analysis complete: $($report.Cards.Count) candidate(s). These are proposed settings, not UEM validation."
}
catch {
    $detail = $_ | Out-String
    [IO.File]::WriteAllText((Join-Path $RunDirectory 'worker-error.txt'), $detail)
    Write-UemRunJson -Path (Join-Path $RunDirectory 'status.json') -Value ([pscustomobject]@{
        State = 'Failed'; Message = $_.Exception.Message; UpdatedUtc = [DateTime]::UtcNow.ToString('o')
    })
    exit 1
}
