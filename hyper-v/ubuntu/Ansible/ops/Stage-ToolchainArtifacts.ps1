<#
.SYNOPSIS
    Acquire, verify, and stage the toolchain artifacts the Ansible toolchain
    flow (playbooks/provision-toolchains.yml) installs, then emit the concrete
    pinned versions those roles must be given.

.DESCRIPTION
    This is the consumer half of plan step 5.5's acquire/verify/stage gate.
    The substrate roles (Common-Ansible jdk / dotnet_sdk / dotnet_tools) pull
    their tarballs / packages from the host file server by archive name and
    deliberately do NOT verify a checksum at install (they trust the file
    server). Integrity therefore lives HERE, in the deploying consumer that
    owns the estate's egress: for each desired toolchain this script

      1. resolves the operator's loose pin against upstream into a concrete
         { resolved version, archive name, checksum, download URL } - reusing
         the reconciler's own pure resolvers so resolution stays one source
         of truth (Resolve-AdoptiumRelease / Resolve-DotnetSdkRelease /
         Resolve-PowerShellRelease and, for NuGet tools, the
         registration+catalog hash + ConvertFrom-NugetHashBase64 from
         Invoke-DotnetToolAcquisition);
      2. downloads the artifact from upstream and verifies its checksum,
         failing the whole staging run (nothing reaches any VM) on a mismatch;
      3. stages the verified artifact into the served directory under the EXACT
         archive name the role re-derives and pulls by;
      4. writes a per-artifact lockfile pinning { resolvedVersion, checksum,
         sourceUrl } - the equivalent of the reconciler's per-cache lockfile -
         so a re-run reuses the staged bytes instead of re-fetching; and
      5. writes a resolved-config document carrying the CONCRETE pins.

    The concrete pins in (5) are the point of the pin: the jdk / dotnet_sdk
    roles re-resolve on the target, so handing them the exact resolved version
    (e.g. "21.0.5+11" rather than "21") is what stops the target picking a
    newer upstream build than the one this step verified and staged. The
    powershell role is stricter still - it composes its archive name from the
    version and REJECTS a loose pin outright - so for that role the concrete
    pin is not an optimisation but the only accepted input. The wrapper
    forwards that document to ansible-playbook as an --extra-vars override.

    The work is in the functions under staging\, one per file.
    This script holds the parameters, loads them, and calls
    Invoke-ToolchainStaging behind a run guard, so dot-sourcing it loads the
    functions and runs nothing.

.NOTES
    Runs on the Windows host (SecretManagement + upstream egress live there),
    invoked by ops/_stage-toolchain-artifacts.sh before the bridge starts the
    file server. Reads Common.PowerShell for the retry helper the reused
    resolvers call; that import happens in the run-guarded entry block so a
    dot-source (test) load pulls in no modules.
#>

[CmdletBinding()]
param(
    # Loose desired-state source A: a JSON file. Primary input for tests and
    # the interim operator-supplied spec. Shape is a per-host map keyed by
    # vmName (every host and every key optional):
    #   { "ubuntu-01": { "jdk_versions": ["21"],
    #                    "dotnet_sdk_versions": [{"channel":"10.0","version":"10.0"}],
    #                    "dotnet_tools_tools": [{"id":"...","version":"5.4.4"}],
    #                    "powershell_versions": ["7.6"] } }
    [Parameter()]
    [string] $ToolchainsConfigPath,

    # Loose desired-state source B: read the per-VM VmProvisionerConfig-<Secret
    # Suffix> secret from the local VmProvisioner vault (the same secret the
    # bridge reads for its inventory, so desired-state and inventory share one
    # SSOT), and aggregate every VM's javaDevKit / dotnetSdk / dotnetTools /
    # powershell into the per-host map the resolve/stage half below consumes.
    [Parameter()]
    [string] $SecretSuffix,

    # The directory the bridge's host file server will serve. Every verified
    # artifact is staged here under its role-pull archive name. Defaults under
    # LOCALAPPDATA so re-runs share a cache slot.
    [Parameter()]
    [string] $StagingDir,

    # Where the concrete pinned-versions document is written. Defaults inside
    # the staging dir. The wrapper forwards it to ansible-playbook as an
    # --extra-vars override.
    [Parameter()]
    [string] $ResolvedConfigPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Reuse the reconciler's pure resolvers and the NuGet hash converter rather
# than re-deriving upstream-resolution logic in a second place. The relative
# reach into up/jdk and up/dotnet is a deliberate in-repo single-source-of-
# truth dependency (Ansible slice -> reconciler resolvers), documented so a
# reader knows the coupling is intentional. Invoke-DotnetToolAcquisition.ps1
# is dot-sourced only for ConvertFrom-NugetHashBase64; its Invoke-* function
# is not called here.
. "$PSScriptRoot\..\..\PowerShell\up\jdk\Resolve-AdoptiumRelease.ps1"
. "$PSScriptRoot\..\..\PowerShell\up\dotnet\Resolve-DotnetSdkRelease.ps1"
. "$PSScriptRoot\..\..\PowerShell\up\dotnet\Invoke-DotnetToolAcquisition.ps1"
. "$PSScriptRoot\..\..\PowerShell\up\powershell\Resolve-PowerShellRelease.ps1"

# Desired-state now lives in the per-VM VmProvisionerConfig (the same secret the
# bridge reads for its inventory), so the vault source reuses that vault's
# single "vault -> validated VMs" entry point and projects each VM's toolchain
# fields into a per-host map keyed by vmName. Both are dot-sourced (functions
# only, no load-time side effects) for the same reason as the resolvers above.
. "$PSScriptRoot\..\..\PowerShell\common\config\Read-VmProvisionerConfig.ps1"
. "$PSScriptRoot\ConvertTo-PerVmToolchainConfig.ps1"

# The Infrastructure.Network.Windows floor the relay check imports at,
# and the port it looks for the relay on.
. "$PSScriptRoot\..\..\PowerShell\common\config\Get-NetworkModuleMinimumVersion.ps1"
. "$PSScriptRoot\..\..\PowerShell\common\network\Get-RouterSshRelayListenPort.ps1"

# The staging functions themselves.
. "$PSScriptRoot\staging\Assert-RouterRelayForStaging.ps1"
. "$PSScriptRoot\staging\Get-ToolchainArrayField.ps1"
. "$PSScriptRoot\staging\Invoke-ToolchainStaging.ps1"
. "$PSScriptRoot\staging\Read-ToolchainDesiredState.ps1"
. "$PSScriptRoot\staging\Resolve-NugetPackageHash.ps1"
. "$PSScriptRoot\staging\Save-VerifiedArtifact.ps1"

# Run-guarded entry: only when executed as a script (pwsh -File ...), not when
# dot-sourced by the Pester suite. Common.PowerShell is imported here (not at
# load time) so a dot-source pulls in no modules; the reused resolvers call
# its retry helper on the live metadata path.
if ($MyInvocation.InvocationName -ne '.') {

    Import-Module Common.PowerShell -ErrorAction Stop
    Invoke-ToolchainStaging `
        -ConfigPath $ToolchainsConfigPath `
        -Suffix $SecretSuffix `
        -StagingDirectory $StagingDir `
        -ResolvedConfigOut $ResolvedConfigPath
}
