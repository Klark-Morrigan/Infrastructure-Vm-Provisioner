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
# ---------------------------------------------------------------------------

function Get-NetworkModuleMinimumVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    '1.7.0'
}
