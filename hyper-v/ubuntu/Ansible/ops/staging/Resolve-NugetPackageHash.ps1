<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Resolve-NugetPackageHash
#   Follow NuGet v3 registration -> catalogEntry to the authoritative
#   SHA-512 packageHash for a tool, returned as uppercase hex alongside the
#   .nupkg download URL. Mirrors the reconciler's tool-acquisition metadata
#   walk; ConvertFrom-NugetHashBase64 is the reused converter.
# ---------------------------------------------------------------------------
function Resolve-NugetPackageHash {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Id,
        [Parameter(Mandatory)] [string] $Version
    )

    $idLower = $Id.ToLowerInvariant()
    $sourceUrl = "https://www.nuget.org/api/v2/package/$Id/$Version"

    $registrationUrl =
        "https://api.nuget.org/v3/registration5-semver1/$idLower/$Version.json"

    $registration = Invoke-RestMethod `
        -Uri $registrationUrl `
        -UseBasicParsing

    $catalogProp = $registration.PSObject.Properties['catalogEntry']
    $catalogUrl = $catalogProp `
        ? [string]$catalogProp.Value `
        : $null

    if ([string]::IsNullOrEmpty($catalogUrl)) {
        throw (
            "Stage-ToolchainArtifacts: registration for '$Id@$Version' at " +
            "'$registrationUrl' has no catalogEntry URL; cannot pin a hash."
        )
    }

    $catalog = Invoke-RestMethod `
        -Uri $catalogUrl `
        -UseBasicParsing

    $hashProp = $catalog.PSObject.Properties['packageHash']
    $algoProp = $catalog.PSObject.Properties['packageHashAlgorithm']

    $hash64 = $hashProp `
        ? [string]$hashProp.Value `
        : $null

    $algo = $algoProp `
        ? [string]$algoProp.Value `
        : $null

    if ([string]::IsNullOrEmpty($hash64) `
            -or [string]::IsNullOrEmpty($algo)) {

        throw (
            "Stage-ToolchainArtifacts: catalog entry for '$Id@$Version' at " +
            "'$catalogUrl' is missing packageHash / packageHashAlgorithm."
        )
    }
    if ($algo -ine 'SHA512') {
        throw (
            "Stage-ToolchainArtifacts: '$Id@$Version' advertises hash " +
            "algorithm '$algo'; only SHA512 is supported."
        )
    }

    return [pscustomobject]@{
        HashHex = (ConvertFrom-NugetHashBase64 -Base64 $hash64)
        SourceUrl = $sourceUrl
    }
}
