<#
.SYNOPSIS
    Bring an already-provisioned Hyper-V Ubuntu fleet back to SSH-ready after
    a host reboot: power every VM on, then wait until each answers an SSH
    banner, walking each environment router-first.

.DESCRIPTION
    The host-reboot recovery action. Reads VmProvisionerConfig, powers the
    whole fleet on via Invoke-VmFleetPowerOn, then for each environment
    (grouped by privateSwitchName) checks reachability router-first:

      - Routers are readied before their workloads. A workload sits on a
        per-environment private switch the host has no route to (feature 53),
        so it is only reachable through a live router acting as its SSH jump
        host. A router that fails power-on or never answers marks itself
        Unreachable and short-circuits its workloads to
        "Unreachable (router not ready)" without a wasted tunnel attempt.
      - Standalone VMs (an environment with no router) are probed directly.

    "Ready" means powered + booted + an SSH- banner answering on port 22 -
    NOT a credentialed login. Reachability is delegated to the shared
    Wait-VmSshAccessible helper (the single source of truth create-vm.ps1
    also uses), so this script and provisioning agree on what "accessible"
    means. The reboot-recovery deadline is shorter than create-vm's
    first-boot budget: an existing VM is only rebooting, not installing.

    Idempotent: a fleet that is already up and reachable reports every VM
    Ready with exit code 0 and changes no Hyper-V state.

.NOTES
    REQUIREMENTS
    - Windows 11 with Hyper-V enabled.
    - Run as Administrator (Hyper-V cmdlets require elevation).
    - Microsoft.PowerShell.SecretManagement + Microsoft.PowerShell.SecretStore
      installed by setup-secrets.ps1.
    - PowerShell 7+.

    FAILURE POLICY
    - One bad VM never strands the rest. Power-on failures, router failures,
      and per-VM timeouts are recorded and folded into a final aggregate;
      exit code 1 if any VM is not Ready, 0 otherwise. The script never
      throws past the orchestration loop.
    - The controller -> router SSH relay is checked too, and a broken one
      also exits 1. Every readiness probe above runs host-side, where the
      router's Internal-switch IP is directly routable; the controller
      reaches it from WSL through a host portproxy instead. Without this
      check a fleet could report every VM Ready while every Ansible flow
      failed as an opaque UNREACHABLE.

    RELATION TO start-vms.ps1
    - start-vms.ps1 is power-on only - the lighter path for an operator about
      to RDP. ensure-vms-ready.ps1 is power-on PLUS the readiness wait, for
      an operator about to SSH (or automation that needs the fleet reachable).

    SECURITY
    - No secrets are passed as command-line arguments or written to disk.
      All sensitive values are read at runtime from the encrypted vault.
#>

[CmdletBinding()]
param(
    # Required. See provision.ps1 for the suffix contract.
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $SecretSuffix
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\common\config\Group-VmsByEnvironment.ps1"
. "$PSScriptRoot\common\config\Read-VmProvisionerConfig.ps1"
. "$PSScriptRoot\common\network\Get-HostNetworkRepairCommand.ps1"
. "$PSScriptRoot\common\network\Resolve-ExistingRouterIp.ps1"
. "$PSScriptRoot\common\network\Test-FleetRouterRelay.ps1"
. "$PSScriptRoot\common\power\Invoke-VmFleetPowerOn.ps1"
. "$PSScriptRoot\common\power\Write-FleetPowerOnReport.ps1"
. "$PSScriptRoot\common\ssh\Invoke-FleetReadinessCheck.ps1"
. "$PSScriptRoot\common\ssh\Resolve-FleetReadiness.ps1"
. "$PSScriptRoot\common\ssh\Resolve-VmReadinessStatus.ps1"
. "$PSScriptRoot\common\ssh\Write-FleetReadinessReport.ps1"

# Dot-sourcing this installs and loads every module the provisioner needs:
# Infrastructure.HyperV for the power-on and the SSH probes,
# Infrastructure.Network.Windows for the relay check.
. "$PSScriptRoot\Install-ModuleDependencies.ps1"

exit (Invoke-FleetReadinessCheck -SecretSuffix $SecretSuffix)
