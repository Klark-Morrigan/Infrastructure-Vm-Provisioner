<#
.NOTES
    Do not run this file directly. Dot-sourced by provision.ps1 and by
    scripts\Update-RouterFirewall.ps1, after Test-RouterUsesExternalDhcp.ps1.
#>

# ---------------------------------------------------------------------------
# Get-RouterManagementAddress
#   The one address a router VM takes SSH from on its upstream side: the host
#   that manages it. Empty when no such address can be named.
#
#   On the Internal+ICS topology the management host is the router's
#   configured gateway. The provisioner connects from that address, and so
#   does the controller's relay, since the host's portproxy opens the onward
#   connection itself.
#
#   Under externalDhcp the router leases its upstream address and has no
#   configured gateway, so there is nothing to name.
#
#   One function because two things must agree on it: the seed that builds a
#   new router's firewall, and the tool that brings a running router's
#   firewall up to date.
# ---------------------------------------------------------------------------

function Get-RouterManagementAddress {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object] $Vm
    )

    if (Test-RouterUsesExternalDhcp -Vm $Vm) {
        return ''
    }

    [string] $Vm.gateway
}
