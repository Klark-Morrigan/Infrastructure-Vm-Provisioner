<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Save-VerifiedArtifact
#   Download Url to Destination and verify its checksum, or reuse an already
#   staged+pinned copy. The verification is the integrity gate the roles skip:
#   a mismatch removes the partial file and throws, so nothing corrupt is ever
#   left in the served directory. A sidecar <archive>.lock.json pins the
#   resolution so a re-run with a matching hash skips the download entirely.
# ---------------------------------------------------------------------------
function Save-VerifiedArtifact {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Destination,
        [Parameter(Mandatory)] [string] $ExpectedHashHex,
        [Parameter(Mandatory)] [ValidateSet('SHA256', 'SHA512')] [string] $Algorithm,
        [Parameter(Mandatory)] [string] $ResolvedVersion
    )

    $lockPath = "$Destination.lock.json"

    # Cache hit: a staged artifact plus a lockfile whose pinned hash still
    # matches the bytes on disk. Reuses the verified copy instead of paying
    # the download again, matching the reconciler's lockfile-authoritative
    # reuse.
    if ((Test-Path -LiteralPath $lockPath) `
            -and (Test-Path -LiteralPath $Destination)) {

        $onDisk = (Get-FileHash `
            -LiteralPath $Destination `
            -Algorithm $Algorithm).
            Hash

        if ($onDisk -ieq $ExpectedHashHex) {
            [Console]::Error.WriteLine("  Cache hit: $Destination")
            return
        }
    }

    [Console]::Error.WriteLine("  Fetching $Url")
    Invoke-WebRequest `
        -Uri $Url `
        -OutFile $Destination `
        -UseBasicParsing

    $actual = (Get-FileHash `
        -LiteralPath $Destination `
        -Algorithm $Algorithm).
        Hash

    if ($actual -ine $ExpectedHashHex) {

        # Remove the corrupt/partial file so the served directory never
        # exposes an unverified artifact and a re-run starts clean.
        Remove-Item `
            -LiteralPath $Destination `
            -Force `
            -ErrorAction SilentlyContinue

        throw (
            "Stage-ToolchainArtifacts: checksum mismatch for '$Destination'. " +
            "Upstream advertised '$ExpectedHashHex' but the download from " +
            "'$Url' hashed to '$actual'. Nothing staged."
        )
    }

    # Pin only after a clean verify, so an aborted run leaves no stale lock.
    [pscustomobject]@{
            resolvedVersion = $ResolvedVersion
            checksum = $ExpectedHashHex
            algorithm = $Algorithm
            sourceUrl = $Url
        } |
        ConvertTo-Json |
        Set-Content `
            -LiteralPath $lockPath `
            -Encoding UTF8

    [Console]::Error.WriteLine("  Staged + pinned: $Destination")
}
