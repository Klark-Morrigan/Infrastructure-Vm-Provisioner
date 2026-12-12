<#
.SYNOPSIS
    Operator entry point for checking that the controller can actually
    reach the router VM over the host SSH relay. Run it when an Ansible
    flow reports UNREACHABLE, or after any host networking change (ICS
    toggle, switch recreate, host reboot, Wi-Fi LAN change).

.DESCRIPTION
    Thin wrapper around Test-RouterSshRelay in
    Infrastructure.Network.Windows. Every flow that reaches a workload VM
    tunnels through the router as an SSH jump host, and from WSL that hop
    goes through a host-side netsh portproxy - so when the relay is dead,
    every one of those flows fails as an opaque
    "Connection timed out during banner exchange" UNREACHABLE with no
    indication of which layer broke. This script answers that in one line.

    READ-ONLY toward the host network. It changes no relay, rule or adapter
    and repairs nothing, so it is safe to run at any time and against a live
    estate. When it reports a fault, the repair is
    `Test-HostNetworkPreflight.ps1 -AutoRepair`, which re-lays the relay
    (among other things).

    Before the check it installs the Infrastructure.Network.Windows version
    the provisioner requires, from PSGallery, when the host does not have it.
    A host that already has it makes no network call.

    WHAT IT PROVES, AND WHAT IT DOES NOT. The probe targets the host-side
    listen endpoint rather than the router's own IP, deliberately:
    connecting straight to the router bypasses the relay and would report
    healthy while every WSL-side consumer is broken. Being host-side
    loopback, the socket probe does not traverse the Windows Firewall, so
    the cmdlet also reads the firewall companion rule: a deleted rule
    leaves the relay answering on the host and dead from WSL. It proves the
    rule exists, not that WSL traffic passes it.

    EXIT CODES. Three, not two, so "the relay is broken" and "I could not
    look" are never confused - they call for completely different actions:

      0  healthy
      1  the relay is BROKEN. The probe ran and reported a fault
      2  the check COULD NOT RUN - the Infrastructure.Network.Windows
         version it needs could not be installed, or the check broke
         before a verdict. Says nothing about the relay

    No automated flow gates on this today. Every Ansible flow is gated by
    Common-Ansible's own WSL-side probe
    (ops/virtual-machines/_assert-router-reachable.sh, reached via
    _run-playbook.sh -> resolve_router), which traverses the Windows
    Firewall as well and so is the stronger check where it applies. This
    script exists for the host-side cases that run no playbook: an
    operator at a prompt, and ensure-vms-ready.ps1 (which calls the
    cmdlet directly rather than this wrapper).

.PARAMETER ListenPort
    Host-side listen port of the relay. Must match what Set-RouterSshRelay
    laid; both default to 2222.

.PARAMETER TimeoutSeconds
    Budget for the TCP connect and the banner read. Defaults to 5.

.EXAMPLE
    .\scripts\Test-RouterAccess.ps1

.EXAMPLE
    .\scripts\Test-RouterAccess.ps1 -TimeoutSeconds 10
#>

[CmdletBinding()]
param(
    [int] $ListenPort,
    [int] $TimeoutSeconds
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$powerShellRoot = Join-Path $repoRoot 'hyper-v\ubuntu\PowerShell'

. (Join-Path $powerShellRoot 'common\modules\Import-ModuleInstallFunctions.ps1')
. (Join-Path $powerShellRoot 'common\network\Get-HostNetworkRepairCommand.ps1')
. (Join-Path $powerShellRoot 'common\network\Get-RouterSshRelayListenPort.ps1')
. (Join-Path $powerShellRoot 'common\network\Invoke-RouterAccessCheck.ps1')
. (Join-Path $powerShellRoot 'common\ui\Write-CheckCouldNotRunNotice.ps1')

# Only what the operator typed is passed on, so each default has one home.
exit (Invoke-RouterAccessCheck @PSBoundParameters)
