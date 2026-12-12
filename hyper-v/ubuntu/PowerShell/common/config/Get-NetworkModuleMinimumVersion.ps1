<#
.NOTES
    Do not run this file directly. Dot-sourced by every script that installs or
    imports Infrastructure.Network.Windows.
#>

# ---------------------------------------------------------------------------
# Get-NetworkModuleMinimumVersion
#   The lowest Infrastructure.Network.Windows version the provisioner works
#   with. One source for every script that installs or imports the module, so
#   they cannot ask for different versions: a script left on an older floor
#   loads a module without the fix the others rely on.
#
#   Raise it here, and only here, when the provisioner starts to depend on a
#   newer release.
#
#   Why 1.7.0:
#     - Below it the relay's firewall rule admits all of 172.16.0.0/12, a
#       range public networks hand out. On such a network any client could
#       reach the router's password SSH through the portproxy. From 1.7.0
#       the rule admits only WSL's own network.
#     - Below it the rule is laid, and checked, only while the WSL VM
#       happens to be running. Re-laying the relay with the VM idle skips
#       the rule, and the check passes.
#
#   What the floor already covered before that:
#     - 1.6.0: Test-RouterSshRelay reads the relay's firewall rule, so a
#       deleted rule no longer reads as a healthy relay, and
#       Remove-RouterSshRelay no longer deletes the rule another router's
#       relay on the same port still needs.
#     - 1.5.0: two preflight FAILs that misdirected. Test-RouterSshRelay
#       reported a refused connect as a generic .NET error instead of the
#       re-lay instruction, and the ICS-proxy verdict described its fix in
#       prose rather than shipping the commands.
#     - 1.3.0: Get-WirelessNetAdapter, which the preflight and its manual
#       wrapper use to resolve the Wi-Fi adapter.
#     - 1.1.0: Get-IcsDnsFailureDiagnostics.
#     - 0.6.0: Set-RouterSshPortProxyFirewall's reboot-stable scoping.
# ---------------------------------------------------------------------------

function Get-NetworkModuleMinimumVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    '1.7.0'
}
