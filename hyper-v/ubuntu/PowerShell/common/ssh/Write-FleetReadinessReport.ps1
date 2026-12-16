<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by ensure-vms-ready.ps1.
#>

# ---------------------------------------------------------------------------
# Write-FleetReadinessReport
#
#   Prints each VM's readiness, then one line of counts:
#   Ready, Unreachable and Power-on failed.
#
#   A VM held back because its router was not ready counts as Unreachable;
#   its own line keeps the precise reason.
# ---------------------------------------------------------------------------

function Write-FleetReadinessReport {
    [CmdletBinding()]
    param(
        # What Resolve-FleetReadiness returned as VmReadiness.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $VmReadiness
    )

    Write-Host ""

    foreach ($entry in $VmReadiness) {

        Write-Host (
            "{0}: {1}" -f
            $entry.VmName,
            $entry.Status)
    }

    $readyCount = @($VmReadiness |
        Where-Object IsReady).
        Count

    $powerOnFailedCount = @($VmReadiness |
        Where-Object HasPowerOnFailed).
        Count

    $unreachableCount = $VmReadiness.Count `
        - $readyCount `
        - $powerOnFailedCount

    Write-Host ""

    Write-Host (
        "Ready: {0}, Unreachable: {1}, Power-on failed: {2}" -f
        $readyCount,
        $unreachableCount,
        $powerOnFailedCount) `
        -ForegroundColor Cyan
}
