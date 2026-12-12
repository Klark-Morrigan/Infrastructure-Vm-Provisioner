<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by provision.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-FleetVmCreation
#
#   Creates and boots each new VM, waiting for its SSH, then lays the
#   controller -> router SSH relay to any router whose address only
#   creation revealed.
#
#   A router's first NIC goes on its external switch, and Invoke-VmCreation
#   adds the private one; a workload's only NIC goes on its environment's
#   private switch.
#
#   A DHCP router has no address until Invoke-VmCreation discovers it,
#   so Invoke-HostNetworkSetup could lay only the relay's firewall rule.
#   Laying the relay again is a no-op for a router whose address it already
#   had.
# ---------------------------------------------------------------------------

function Invoke-FleetVmCreation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $NewVms
    )

    foreach ($vm in $NewVms) {

        $primarySwitchName = $vm.kind -eq 'router' `
            ? $vm.externalSwitchName `
            : $vm.privateSwitchName

        Invoke-VmCreation `
            -Vm $vm `
            -SwitchName $primarySwitchName
    }

    foreach ($routerVm in @($NewVms |
            Where-Object { $_.kind -eq 'router' })) {

        $hasRouterAddress = $routerVm.PSObject.Properties['ipAddress'] `
            -and $routerVm.ipAddress

        if ($hasRouterAddress) {
            Set-RouterSshRelay -ConnectAddress $routerVm.ipAddress
        }
    }
}
