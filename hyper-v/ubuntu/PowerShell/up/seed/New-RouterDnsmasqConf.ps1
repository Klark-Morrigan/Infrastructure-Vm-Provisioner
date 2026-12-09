<#
.NOTES
    Do not run this file directly. Dot-sourced by provision.ps1.
#>

# ---------------------------------------------------------------------------
# New-RouterDnsmasqConf
#   The router VM's dnsmasq config, as the text of /etc/dnsmasq.d/router.conf.
#
#   bind-interfaces restricts the listener to the given address only. The
#   default is to bind the wildcard and accept queries on any interface, so
#   without it the resolver meant for the workloads would also answer on the
#   router's upstream side.
#
#   no-resolv stops dnsmasq from reading /etc/resolv.conf for upstream
#   resolvers: the upstream is whatever the operator configured on the VM,
#   full stop.
# ---------------------------------------------------------------------------

function New-RouterDnsmasqConf {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # The router's address on priv0: where the workloads send queries.
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $ListenAddress,

        # The resolver dnsmasq forwards to.
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $UpstreamDns
    )

    @"
no-resolv
interface=priv0
bind-interfaces
listen-address=$ListenAddress
server=$UpstreamDns
"@
}
