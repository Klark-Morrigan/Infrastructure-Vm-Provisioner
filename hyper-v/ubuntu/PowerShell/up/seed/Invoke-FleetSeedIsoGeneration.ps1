<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by provision.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-FleetSeedIsoGeneration
#
#   Writes the cloud-init seed ISO of each VM about to be created:
#   the two-NIC seed for a router, the one-NIC seed for a workload.
#
#   Only for new VMs: an existing VM ran cloud-init on its first boot,
#   and a seed only takes effect then.
# ---------------------------------------------------------------------------

function Invoke-FleetSeedIsoGeneration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $NewVms
    )

    foreach ($vm in $NewVms) {

        # The schema defaults kind to 'workload', so these two cover every VM.
        if ($vm.kind -eq 'router') {
            Invoke-RouterSeedIsoGeneration -Vm $vm
        }
        else {
            Invoke-SeedIsoGeneration -Vm $vm
        }
    }
}
