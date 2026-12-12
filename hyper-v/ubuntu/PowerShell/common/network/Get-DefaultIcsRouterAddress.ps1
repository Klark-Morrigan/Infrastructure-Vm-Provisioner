<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-PreflightFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Get-DefaultIcsRouterAddress
#
#   The static address a router VM takes on the ICS network in the documented
#   layout.
#
#   The manual preflight reads no config, so this is where it re-lays the
#   controller -> router SSH relay unless the operator names another address.
# ---------------------------------------------------------------------------

function Get-DefaultIcsRouterAddress {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    '192.168.137.11'
}
