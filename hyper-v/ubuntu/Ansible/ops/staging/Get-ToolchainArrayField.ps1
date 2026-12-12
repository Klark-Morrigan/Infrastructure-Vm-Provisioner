<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Get-ToolchainArrayField
#   StrictMode-safe read of an optional array field off the parsed config.
#   A missing or null field reads as an empty array so an absent toolchain
#   section simply stages nothing (and later uninstalls it on the target).
# ---------------------------------------------------------------------------
function Get-ToolchainArrayField {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Config,
        [Parameter(Mandatory)] [string] $Name
    )

    # ,@(...) preserves array shape across the return so a single-element
    # section does not unwrap to a scalar (and the empty case does not unroll
    # to $null) - the shape trap the no-bare-return-empty-array lint guards.
    $prop = $Config.PSObject.Properties[$Name]
    if ($null -eq $prop `
            -or $null -eq $prop.Value) {

        return , @()
    }
    return , @($prop.Value)
}
