<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by every script that reports a broken relay.
#>

# ---------------------------------------------------------------------------
# Get-HostNetworkRepairCommand
#
#   The command an operator runs, from the repo root, to repair the host
#   network and re-lay the controller -> router SSH relay.
#
#   Every report of a broken relay ends by naming it,
#   so it is held once: a moved script would otherwise leave some of them
#   pointing at a path that no longer exists.
# ---------------------------------------------------------------------------

function Get-HostNetworkRepairCommand {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    '.\hyper-v\ubuntu\PowerShell\Test-HostNetworkPreflight.ps1 -AutoRepair'
}
