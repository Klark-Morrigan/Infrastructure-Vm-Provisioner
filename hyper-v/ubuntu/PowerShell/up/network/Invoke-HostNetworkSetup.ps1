<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by provision.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-HostNetworkSetup
#
#   Puts in place, for each environment with a router, everything on the host
#   that has to exist before any VM is touched: the switches, a passing
#   network preflight, the controller -> router SSH relay, and the router each
#   workload tunnels through.
#
#   provision.ps1 runs it first, so a misconfigured host fails in seconds
#   rather than after the disk copies and downloads.
#
#   The order within an environment matters:
#     1. legacy NAT state is cleared first,
#        so it cannot fail the preflight's IP collision check;
#     2. both switches exist before the preflight, whose first check is
#        that the switch is there;
#     3. the preflight repairs what it can, since no VM is alive yet for an
#        ICS toggle to disrupt;
#     4. an existing router's address is looked up, then the relay is laid
#        to it; a router whose address is not known yet (DHCP, not created
#        yet) gets the relay's firewall rule now and its portproxy once
#        Invoke-FleetVmCreation has created it;
#     5. each workload is stamped with its router as _RouterVm,
#        which is how its SSH wait and post-provisioning find the jump host.
#
#   An environment with no router has no host-side network to set up.
# ---------------------------------------------------------------------------

function Invoke-HostNetworkSetup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $VmDefs,

        # Lets the preflight pass a failed internet-route check as a WARN.
        [switch] $AllowInternetRouteFault
    )

    foreach ($environment in @(Group-VmsByEnvironment -VmDefs $VmDefs)) {

        if (@($environment.RouterVms).Count -eq 0) {
            continue
        }

        $routerVm = @($environment.RouterVms)[0]

        Invoke-NetworkSetup `
            -RouterVm $routerVm `
            -WorkloadVms $environment.WorkloadVms

        Initialize-ExternalSwitch `
            -Name $routerVm.externalSwitchName `
            -NetAdapterName $routerVm.externalAdapterName

        Initialize-PrivateSwitch -Name $routerVm.privateSwitchName

        # Only a router with a static upstream has a gateway.
        # Without one the DNS probe target is empty, and the preflight
        # skips its DNS-via-ICS check.
        $dnsProbeTarget = $routerVm.PSObject.Properties['gateway'] `
            ? $routerVm.gateway `
            : $null

        Assert-HostNetworkPreflight `
            -SwitchName $routerVm.externalSwitchName `
            -WanAdapterName $routerVm.externalAdapterName `
            -DnsProbeTarget $dnsProbeTarget `
            -AllowInternetRouteFault:$AllowInternetRouteFault

        Resolve-ExistingRouterIp -RouterVm $routerVm

        $hasRouterAddress = $routerVm.PSObject.Properties['ipAddress'] `
            -and $routerVm.ipAddress

        if ($hasRouterAddress) {
            Set-RouterSshRelay -ConnectAddress $routerVm.ipAddress
        }
        else {
            Set-RouterSshRelay -FirewallOnly
        }

        foreach ($workload in $environment.WorkloadVms) {

            Add-Member `
                -InputObject $workload `
                -MemberType NoteProperty `
                -Name '_RouterVm' `
                -Value $routerVm `
                -Force
        }
    }
}
