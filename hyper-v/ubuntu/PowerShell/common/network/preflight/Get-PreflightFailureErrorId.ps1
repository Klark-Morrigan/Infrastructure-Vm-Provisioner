<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-PreflightFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Get-PreflightFailureErrorId
#
#   The error ID of the record Assert-PreflightFindings throws when a check
#   reports FAIL.
#
#   It is how a caller tells a host that failed its checks from a preflight
#   that broke before it could finish.
#   Both arrive as a terminating error, and only one of them is a verdict.
# ---------------------------------------------------------------------------

function Get-PreflightFailureErrorId {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    'HostNetworkPreflightFailed'
}
