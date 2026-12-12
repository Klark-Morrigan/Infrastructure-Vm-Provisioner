<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by ensure-vms-ready.ps1.
#>

# ---------------------------------------------------------------------------
# Write-FleetPowerOnReport
#
#   Prints one line per VM for what Invoke-VmFleetPowerOn did:
#   already running, started, or failed with its reason.
#
#   Printed before the readiness wait, since it is the first thing to check
#   when that wait times out: whether the fleet was even powered on.
# ---------------------------------------------------------------------------

function Write-FleetPowerOnReport {
    [CmdletBinding()]
    param(
        # What Invoke-VmFleetPowerOn returned: Transitions and Failed.
        [Parameter(Mandatory)]
        [object] $PowerOn
    )

    Write-Host ""

    foreach ($transition in $PowerOn.Transitions) {

        Write-Host (
            "  {0}: {1} -> {2}" -f
            $transition.VmName,
            $transition.EntryState,
            $transition.Action)
    }

    foreach ($failure in $PowerOn.Failed) {

        Write-Host (
            "  {0}: power-on FAILED - {1}" -f
            $failure.VmName,
            $failure.Reason) `
            -ForegroundColor Red
    }
}
