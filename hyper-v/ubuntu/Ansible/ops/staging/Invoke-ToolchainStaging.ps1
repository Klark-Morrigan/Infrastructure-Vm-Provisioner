<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-ToolchainStaging
#   The orchestrator: read desired-state, resolve+verify+stage each toolchain,
#   write the resolved-config pin document, and emit the three KEY=value
#   contract lines the bash wrapper parses (STAGING_DIR / STAGING_VERSION /
#   RESOLVED_CONFIG). Progress narration goes to stderr so stdout carries only
#   the contract.
# ---------------------------------------------------------------------------

function Invoke-ToolchainStaging {
    [CmdletBinding()]
    param(
        [Parameter()] [string] $ConfigPath,
        [Parameter()] [string] $Suffix,
        [Parameter()] [string] $StagingDirectory,
        [Parameter()] [string] $ResolvedConfigOut
    )

    # First, before the staging dir exists and before any upstream call: the
    # whole point is to fail without having spent anything.
    Assert-RouterRelayForStaging

    if ([string]::IsNullOrWhiteSpace($StagingDirectory)) {
        $StagingDirectory =
            Join-Path $env:LOCALAPPDATA 'CommonAutomation\toolchain-staging'
    }
    if ([string]::IsNullOrWhiteSpace($ResolvedConfigOut)) {
        $ResolvedConfigOut = Join-Path $StagingDirectory 'resolved-toolchains.json'
    }
    $null = New-Item `
        -ItemType Directory `
        -Path $StagingDirectory `
        -Force

    $desiredByHost = Read-ToolchainDesiredState `
        -ConfigPath $ConfigPath `
        -Suffix $Suffix

    # Resolve each host's loose pins to concrete builds, staging + verifying
    # each UNIQUE artifact once. The caches memoize across hosts so a JDK / SDK
    # / tool shared by several VMs is resolved, downloaded, and checksum-checked
    # a single time (Save-VerifiedArtifact is itself idempotent via its
    # lockfile, but the caches also skip the redundant upstream metadata fetch).
    $jdkCache = @{} # loose pin -> concrete jdk version
    $sdkCache = @{} # "channel|version" -> { channel, concrete version }
    $toolCache = @{} # "id|version" -> { id, version }
    $pwshCache = @{} # loose pin -> concrete PowerShell version

    # Per-host concrete map. The playbook looks each host up by
    # inventory_hostname; a host absent here installs nothing.
    $resolvedByHost = [ordered]@{}

    # Iterate the property collection directly (not .Properties.Name): under
    # StrictMode, member-enumerating .Name off an EMPTY object - a fleet with no
    # toolchains - throws "property 'Name' cannot be found".
    foreach ($hostProp in $desiredByHost.PSObject.Properties) {

        $vmName = $hostProp.Name
        $cfg = $hostProp.Value

        $hostJdk = @()
        $hostSdk = @()
        $hostTools = @()
        $hostPwsh = @()

        foreach ($pin in (Get-ToolchainArrayField `
                -Config $cfg `
                -Name 'jdk_versions')) {

            $key = [string]$pin
            if (-not $jdkCache.ContainsKey($key)) {

                [Console]::Error.WriteLine("Resolving JDK '$key' ...")

                $r = Resolve-AdoptiumRelease `
                    -Vendor 'temurin' `
                    -Version $key

                Save-VerifiedArtifact `
                    -Url $r.DownloadUrl `
                    -Destination (Join-Path $StagingDirectory $r.ArchiveName) `
                    -ExpectedHashHex $r.Sha256 `
                    -Algorithm 'SHA256' `
                    -ResolvedVersion $r.ResolvedVersion

                # The role accepts a full "21.0.5+11" pin and re-resolves it to
                # this exact build, so the concrete resolved version IS the pin.
                $jdkCache[$key] = $r.ResolvedVersion
            }
            $hostJdk += $jdkCache[$key]
        }

        foreach ($entry in (Get-ToolchainArrayField `
                -Config $cfg `
                -Name 'dotnet_sdk_versions')) {

            $channel = [string]$entry.channel
            $version = [string]$entry.version
            $key = "$channel|$version"

            if (-not $sdkCache.ContainsKey($key)) {

                [Console]::Error.WriteLine("Resolving .NET SDK '$channel' / '$version' ...")

                $r = Resolve-DotnetSdkRelease `
                    -Channel $channel `
                    -RequestedVersion $version

                # The .NET file name is the download URL's leaf, exactly the
                # archive the dotnet_sdk role re-derives and pulls by.
                $archive = Split-Path -Leaf $r.DownloadUrl

                Save-VerifiedArtifact `
                    -Url $r.DownloadUrl `
                    -Destination (Join-Path $StagingDirectory $archive) `
                    -ExpectedHashHex $r.Sha512 `
                    -Algorithm 'SHA512' `
                    -ResolvedVersion $r.ResolvedVersion

                # Pin the channel's resolved SDK to its exact version so the
                # role's re-resolve is deterministic.
                $sdkCache[$key] = [pscustomobject]@{
                    channel = $channel
                    version = $r.ResolvedVersion
                }
            }
            $hostSdk += $sdkCache[$key]
        }

        foreach ($tool in (Get-ToolchainArrayField `
                -Config $cfg `
                -Name 'dotnet_tools_tools')) {

            $id = [string]$tool.id
            $version = [string]$tool.version
            $key = "$id|$version"

            if (-not $toolCache.ContainsKey($key)) {

                [Console]::Error.WriteLine("Resolving .NET tool '$id@$version' ...")

                $meta = Resolve-NugetPackageHash `
                    -Id $id `
                    -Version $version

                $archive = "dotnet-tool-$id-$version.nupkg"

                Save-VerifiedArtifact `
                    -Url $meta.SourceUrl `
                    -Destination (Join-Path $StagingDirectory $archive) `
                    -ExpectedHashHex $meta.HashHex `
                    -Algorithm 'SHA512' `
                    -ResolvedVersion $version

                # Tool pins are already exact (id + exact NuGet version).
                $toolCache[$key] = [pscustomobject]@{
                    id = $id
                    version = $version }
            }
            $hostTools += $toolCache[$key]
        }

        # PowerShell. The concrete pin matters more here than for the other
        # host-pushed toolchains: the powershell role COMPOSES its archive
        # name from the version it is given and makes no upstream call, so a
        # loose pin reaching the target would compose a name that does not
        # exist. Resolving here is what turns '7.6' into the '7.6.4' the
        # staged tarball is actually named after.
        foreach ($pin in (Get-ToolchainArrayField `
                -Config $cfg `
                -Name 'powershell_versions')) {

            $key = [string]$pin
            if (-not $pwshCache.ContainsKey($key)) {

                [Console]::Error.WriteLine("Resolving PowerShell '$key' ...")

                $r = Resolve-PowerShellRelease `
                    -Version $key

                Save-VerifiedArtifact `
                    -Url $r.DownloadUrl `
                    -Destination (Join-Path $StagingDirectory $r.ArchiveName) `
                    -ExpectedHashHex $r.Sha256 `
                    -Algorithm 'SHA256' `
                    -ResolvedVersion $r.ResolvedVersion

                $pwshCache[$key] = $r.ResolvedVersion
            }
            $hostPwsh += $pwshCache[$key]
        }

        # @() casts keep single-element results as JSON arrays.
        $resolvedByHost[$vmName] = [pscustomobject]@{
            jdk_versions = @($hostJdk)
            dotnet_sdk_versions = @($hostSdk)
            dotnet_tools_tools = @($hostTools)
            powershell_versions = @($hostPwsh)
        }
    }

    # The pinned document handed to the roles, keyed by host under a single
    # top-level wrapper key so it rides the play-wide --extra-vars channel
    # without colliding with any role var; the consumer playbook selects each
    # host's entry by inventory_hostname.
    $resolved = [pscustomobject]@{
        toolchains_resolved_by_host = [pscustomobject]$resolvedByHost
    }

    $resolvedJson = $resolved | ConvertTo-Json -Depth 8

    Set-Content `
        -LiteralPath $ResolvedConfigOut `
        -Value $resolvedJson `
        -Encoding UTF8

    # A stable descriptor of exactly what was staged. The file server contract
    # requires a non-empty version string; the toolchain roles pull by archive
    # name and never read it, so a digest of the pinned set is the honest value
    # (it changes only when the staged resolution changes).
    $digestBytes = [System.Text.Encoding]::UTF8.GetBytes($resolvedJson)
    $sha = [System.Security.Cryptography.SHA256]::Create()

    try {
        $stagingVersion =
            ([System.BitConverter]::ToString($sha.ComputeHash($digestBytes)) `
                    -replace '-', '').
                Substring(0, 12).
                ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }

    # Contract lines on stdout for ops/_stage-toolchain-artifacts.sh to parse.
    Write-Output "STAGING_DIR=$StagingDirectory"
    Write-Output "STAGING_VERSION=$stagingVersion"
    Write-Output "RESOLVED_CONFIG=$ResolvedConfigOut"
}
