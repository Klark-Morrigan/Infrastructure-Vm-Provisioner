<#
.NOTES
    Do not run this file directly. Dot-sourced by
    scripts\Update-RouterFirewall.ps1, after Read-VmProvisionerConfig.ps1,
    Get-RouterManagementAddress.ps1, New-RouterNftablesConf.ps1,
    Update-RouterFirewallRuleset.ps1 and Assert-RouterReady.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-RouterFirewallUpdate
#   Brings the firewall of every router VM in a provisioner config up to the
#   ruleset the seed currently builds: what scripts\Update-RouterFirewall.ps1
#   does once its helpers are loaded.
#
#   For each router it builds the ruleset from the router's own config entry,
#   pushes it over SSH (Update-RouterFirewallRuleset), then runs the same
#   readiness check provisioning ends with (Assert-RouterReady). So a router
#   this reports as updated is one the next provisioning run accepts.
#
#   Routers are updated one after another and the first failure stops the
#   run: a ruleset the first router rejects would be rejected by the rest.
#
#   -VmName narrows the run to one router. A name that is not a router in the
#   config is an error rather than a silent no-op.
# ---------------------------------------------------------------------------

function Invoke-RouterFirewallUpdate {
    [CmdletBinding()]
    param(
        # Suffix appended to 'VmProvisionerConfig' to form the secret name.
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $SecretSuffix,

        # Update only this router. Omit to update every router in the config.
        [string] $VmName,

        [TimeSpan] $SshOpenTimeout = [TimeSpan]::FromSeconds(30)
    )

    $vms = Read-VmProvisionerConfig -SecretSuffix $SecretSuffix

    $routers = @($vms | Where-Object {
        $_.PSObject.Properties['kind'] -and $_.kind -eq 'router'
    })

    if ($VmName) {
        $routers = @($routers | Where-Object vmName -eq $VmName)
    }

    if ($routers.Count -eq 0) {

        $wanted = $VmName `
            ? "a router VM named '$VmName'" `
            : 'any router VM'

        throw "The provisioner config (suffix '$SecretSuffix') does not hold $wanted."
    }

    foreach ($router in $routers) {

        Write-Host ""
        Write-Host "--- Router firewall: $($router.vmName) ---" -ForegroundColor Cyan

        $ruleset = New-RouterNftablesConf `
            -ManagementAddress (Get-RouterManagementAddress -Vm $router)

        $session = New-VmSshClientWithJump `
            -Vm $router `
            -Timeout $SshOpenTimeout

        try {

            Update-RouterFirewallRuleset `
                -SshClient $session.Client `
                -VmName $router.vmName `
                -Ruleset $ruleset

            Assert-RouterReady `
                -SshClient $session.Client `
                -VmName $router.vmName `
                -PrivateIpAddress $router.privateIpAddress
        }
        finally {

            # A Dispose failure must not mask the error that got us here.
            try { $session.Dispose() } catch { $null = $_ }
        }
    }
}
