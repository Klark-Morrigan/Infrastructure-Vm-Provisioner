<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by ensure-vms-ready.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-FleetReadinessCheck
#
#   What ensure-vms-ready.ps1 does: powers the fleet on, waits for every VM
#   to answer SSH, checks the controller's relay to the router, and returns
#   the exit code.
#
#     0  every VM is Ready and the relay, when there is one, works
#     1  a VM is not Ready, or the relay is broken
#
#   A broken relay fails the run although every VM is up:
#   the callers this serves reach the VMs through it.
#
#   A VM that fails is recorded and the rest carry on;
#   only a config that cannot be read stops the run, before any VM is touched.
# ---------------------------------------------------------------------------

function Invoke-FleetReadinessCheck {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $SecretSuffix
    )

    $exitFleetReady = 0
    $exitFleetNotReady = 1

    # Each VM's budget for answering after a reboot.
    #
    # Shorter than create-vm.ps1's 10-minute first-boot window:
    # an existing VM downloads and installs nothing on the way up,
    # so a long wait here means it is not coming back.
    #
    $readinessTimeoutMinutes = 5

    $vmDefs = Read-VmProvisionerConfig -SecretSuffix $SecretSuffix

    $powerOn = Invoke-VmFleetPowerOn -VmDefs $vmDefs

    Write-FleetPowerOnReport -PowerOn $powerOn

    $failedPowerOnNames = @($powerOn.Failed |
        ForEach-Object VmName)

    $fleetReadiness = Resolve-FleetReadiness `
        -VmDefs $vmDefs `
        -FailedPowerOnNames $failedPowerOnNames `
        -TimeoutMinutes $readinessTimeoutMinutes

    $isRelayHealthy = Test-FleetRouterRelay `
        -VmReadiness $fleetReadiness.VmReadiness `
        -HasRoutedEnvironment $fleetReadiness.HasRoutedEnvironment

    Write-FleetReadinessReport -VmReadiness $fleetReadiness.VmReadiness

    $isEveryVmReady = @($fleetReadiness.VmReadiness |
        Where-Object { -not $_.IsReady }).Count -eq 0

    return ($isEveryVmReady -and $isRelayHealthy) `
        ? $exitFleetReady `
        : $exitFleetNotReady
}
