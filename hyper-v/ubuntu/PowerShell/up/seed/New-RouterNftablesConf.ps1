<#
.NOTES
    Do not run this file directly. Dot-sourced by provision.ps1 and by
    scripts\Update-RouterFirewall.ps1.
#>

# ---------------------------------------------------------------------------
# New-RouterNftablesConf
#   The router VM's whole nftables ruleset, as the text of /etc/nftables.conf.
#
#   One function because two callers need the same text: the seed writes it
#   into a new router, and Update-RouterFirewallRuleset pushes it to a running
#   one. A router updated in place then carries exactly what a rebuilt one
#   would.
#
#   Interface names (ext0 / priv0) are stable because the router's netplan
#   pins them via set-name.
#
#   FORWARD drops by default: only priv0 -> ext0 may open connections, and
#   ext0 -> priv0 carries replies only. That is what keeps the workloads
#   behind the router unreachable from its upstream side.
#
#   OUTPUT accepts: what the router itself sends is not this ruleset's
#   concern.
#
#   INPUT drops by default. The router's sshd takes password logins, and the
#   host forwards between its Wi-Fi and the upstream switch (ICS needs that),
#   so a device on a network the host joins may be able to reach ext0. On
#   ext0 the router therefore accepts SSH and ping only from the management
#   host. A device elsewhere cannot fake that address and finish a TCP
#   handshake, because the router's replies go to the real host.
#
#   priv0 stays open: the workloads behind it use the router as their gateway
#   and resolver. ICMPv6 stays open on ext0 for neighbour discovery, which
#   only reaches the link itself.
#
#   With no management address to name (see Get-RouterManagementAddress),
#   SSH and ping stay open to any source on ext0.
# ---------------------------------------------------------------------------

function New-RouterNftablesConf {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # The only source address admitted to SSH and ping on ext0.
        # Empty admits any source.
        [Parameter()]
        [AllowEmptyString()]
        [string] $ManagementAddress = ''
    )

    $managementSource = $ManagementAddress `
        ? "ip saddr $ManagementAddress " `
        : ''

    @"
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;
        ct state established,related accept
        iifname "lo" accept
        iifname "priv0" accept
        iifname "ext0" ${managementSource}tcp dport 22 accept
        iifname "ext0" ${managementSource}icmp type echo-request accept
        iifname "ext0" meta l4proto ipv6-icmp accept
    }
    chain forward {
        type filter hook forward priority filter; policy drop;
        iifname "priv0" oifname "ext0" accept
        iifname "ext0" oifname "priv0" ct state established,related accept
    }
    chain output {
        type filter hook output priority filter; policy accept;
    }
}

table ip nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "ext0" masquerade
    }
}
"@
}
