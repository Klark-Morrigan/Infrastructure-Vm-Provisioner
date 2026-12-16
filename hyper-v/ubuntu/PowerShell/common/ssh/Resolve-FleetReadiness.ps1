<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by ensure-vms-ready.ps1.
#>

# ---------------------------------------------------------------------------
# Resolve-FleetReadiness
#
#   Waits for every VM in the fleet to answer SSH, environment by environment,
#   routers before their workloads, and returns one entry per VM.
#
#   A workload sits on a private switch the host has no route to,
#   so it is reached only through its environment's router.
#   A router that failed to power on or never answered marks its workloads
#   "Unreachable (router not ready)" without a wasted tunnel attempt.
#   An environment with no router is probed VM by VM, directly.
#
#   A VM that failed to power on is not waited for: it cannot answer.
#
#   Returns:
#     VmReadiness          one { VmName; Status; IsReady; HasPowerOnFailed }
#                          per VM, in the order the VMs were waited for
#     HasRoutedEnvironment whether any environment has a router, which is
#                          what decides whether the controller's relay to it
#                          is worth checking
# ---------------------------------------------------------------------------

function Resolve-FleetReadiness {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $VmDefs,

        # The VMs Invoke-VmFleetPowerOn could not start.
        [Parameter()]
        [AllowEmptyCollection()]
        [string[]] $FailedPowerOnNames = @(),

        # Each VM's own budget for answering.
        [Parameter(Mandatory)]
        [int] $TimeoutMinutes
    )

    # What Resolve-VmReadinessStatus returns for a VM that answered.
    $readyStatus = 'Ready'

    $powerOnFailedStatus = 'Power-on failed'
    $routerNotReadyStatus = 'Unreachable (router not ready)'

    $vmReadiness = [System.Collections.Generic.List[object]]::new()
    $hasRoutedEnvironment = $false

    # The flags are worked out once here,
    # so a reader of the entries never compares status text.
    function Add-VmReadiness {
        param(
            $VmName,
            $Status)

        $vmReadiness.Add([PSCustomObject] @{
                VmName = $VmName
                Status = $Status
                IsReady = $Status -eq $readyStatus
                HasPowerOnFailed = $Status -eq $powerOnFailedStatus
            })
    }

    foreach ($environment in @(Group-VmsByEnvironment -VmDefs $VmDefs)) {

        $routers = @($environment.RouterVms)
        $workloads = @($environment.WorkloadVms)

        if ($routers.Count -gt 0) {
            $hasRoutedEnvironment = $true
        }

        # The jump host every workload in this environment tunnels through,
        # or $null for an environment whose workloads are probed directly.
        $jumpRouter = $routers.Count -gt 0 `
            ? $routers[0] `
            : $null

        $areRoutersReady = $true

        foreach ($router in $routers) {

            if ($FailedPowerOnNames -contains $router.vmName) {

                Add-VmReadiness `
                    -VmName $router.vmName `
                    -Status $powerOnFailedStatus

                $areRoutersReady = $false

                continue
            }

            # Every VM this sees is already provisioned, so _state is stamped
            # for Resolve-ExistingRouterIp to take its KVP path.
            # A router with a static ipAddress is left as it is.
            if (-not $router.PSObject.Properties['_state']) {

                Add-Member `
                    -InputObject $router `
                    -MemberType NoteProperty `
                    -Name '_state' `
                    -Value 'existing' `
                    -Force
            }

            Resolve-ExistingRouterIp -RouterVm $router

            $status = Resolve-VmReadinessStatus `
                -Vm $router `
                -RouterVm $null `
                -Kind 'router' `
                -TimeoutMinutes $TimeoutMinutes

            Add-VmReadiness `
                -VmName $router.vmName `
                -Status $status

            if ($status -ne $readyStatus) {
                $areRoutersReady = $false
            }
        }

        foreach ($workload in $workloads) {

            if ($FailedPowerOnNames -contains $workload.vmName) {

                Add-VmReadiness `
                    -VmName $workload.vmName `
                    -Status $powerOnFailedStatus

                continue
            }

            if ($null -ne $jumpRouter `
                    -and -not $areRoutersReady) {

                Add-VmReadiness `
                    -VmName $workload.vmName `
                    -Status $routerNotReadyStatus

                continue
            }

            $status = Resolve-VmReadinessStatus `
                -Vm $workload `
                -RouterVm $jumpRouter `
                -Kind 'workload' `
                -TimeoutMinutes $TimeoutMinutes

            Add-VmReadiness `
                -VmName $workload.vmName `
                -Status $status
        }
    }

    [PSCustomObject] @{
        VmReadiness = $vmReadiness.ToArray()
        HasRoutedEnvironment = $hasRoutedEnvironment
    }
}
