<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by ensure-vms-ready.ps1.
#>

# ---------------------------------------------------------------------------
# Test-FleetRouterRelay
#
#   Whether the controller can reach the fleet's router over the host SSH
#   relay, printed as one OK or FAIL line with the repair on a failure.
#
#   The readiness wait runs on the host, where the router's address is
#   routable. The controller reaches it from WSL through a host portproxy,
#   which that wait never touches: a fleet can be all Ready while every
#   Ansible flow fails as UNREACHABLE.
#
#   It answers healthy without probing in two cases.
#   With no router in the fleet, nothing lays a relay.
#   With no VM ready, a failed probe could not tell a stale relay from a
#   router still booting, and the readiness failure already stands.
# ---------------------------------------------------------------------------

function Test-FleetRouterRelay {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        # What Resolve-FleetReadiness returned as VmReadiness.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $VmReadiness,

        [Parameter(Mandatory)]
        [bool] $HasRoutedEnvironment
    )

    $isAnyVmReady = @($VmReadiness | Where-Object IsReady).Count -gt 0

    if (-not $HasRoutedEnvironment `
            -or -not $isAnyVmReady) {

        return $true
    }

    Write-Host ""

    Write-Host `
        "Checking controller -> router SSH relay ..." `
        -ForegroundColor Cyan

    $relay = Test-RouterSshRelay

    if ($relay.Ok) {

        Write-Host `
            "  [OK] $($relay.Reason)" `
            -ForegroundColor Green

        return $true
    }

    Write-Host `
        "  [FAIL] $($relay.Reason)" `
        -ForegroundColor Red

    Write-Host `
        "  Repair: $(Get-HostNetworkRepairCommand)" `
        -ForegroundColor Yellow

    return $false
}
