<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Assert-RouterRelayForStaging
#
#   Fails the staging run, before it resolves or downloads anything, when the
#   controller -> router SSH relay is known to be broken.
#
#   Staging itself runs on the host and needs no relay.
#   The playbook that follows needs it for every host, and its own gate
#   (Common-Ansible's WSL-side probe) fires only at dispatch:
#   after staging has spent a fleet's worth of upstream calls and hashing.
#
#   Checked only when a portproxy entry exists on the port.
#   An estate without a router lays no relay, so there is nothing to verify.
#   A routed estate whose relay was never laid is skipped too;
#   the playbook's gate still catches it, at the cost of the staging run.
#
#   A module that cannot be loaded is warned about, not thrown:
#   it says nothing about the relay, and must not take toolchain provisioning
#   down. Only the early exit is lost.
#
#   The module is imported here and never installed:
#   an install prints to stdout, which carries this script's KEY=value
#   contract. For the same reason every line here goes to stderr.
# ---------------------------------------------------------------------------
function Assert-RouterRelayForStaging {
    [CmdletBinding()]
    param(
        # Must match the port Set-RouterSshRelay laid the relay on.
        [Parameter()] [int] $ListenPort = (Get-RouterSshRelayListenPort)
    )

    $minimumVersion = Get-NetworkModuleMinimumVersion

    try {
        # Below the floor the probe's verdict cannot be trusted: it passes a
        # relay WSL cannot reach, and the playbook fails as UNREACHABLE anyway.
        Import-Module `
            Infrastructure.Network.Windows `
            -MinimumVersion $minimumVersion `
            -ErrorAction Stop
    }
    catch {
        [Console]::Error.WriteLine(
            "  WARN: cannot check the router SSH relay - " +
            "Infrastructure.Network.Windows ${minimumVersion}+ is unavailable. This is no " +
            "verdict on the relay; staging proceeds and the bridge still " +
            "asserts the hop before dispatch.")
        return
    }

    $rules = @(Get-NetshPortProxyRules |
        Where-Object { $_.ListenPort -eq $ListenPort })

    if ($rules.Count -eq 0) {

        [Console]::Error.WriteLine(
            "  No SSH relay configured on port ${ListenPort}; this estate does " +
            "not route through a router jump. Skipping the relay check.")
        return
    }

    $relay = Test-RouterSshRelay -ListenPort $ListenPort
    if (-not $relay.Ok) {
        throw (
            "Stage-ToolchainArtifacts: the controller -> router SSH relay is " +
            "not usable, so every host would fail as UNREACHABLE after " +
            "staging. Refusing to stage. $($relay.Reason)"
        )
    }
    [Console]::Error.WriteLine("  Router SSH relay OK ($($relay.Banner)).")
}
