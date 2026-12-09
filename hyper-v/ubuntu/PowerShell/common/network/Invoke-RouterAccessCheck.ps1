<#
.NOTES
    Do not run this file directly. Dot-sourced by scripts\Test-RouterAccess.ps1,
    after Get-NetworkModuleMinimumVersion.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-RouterAccessCheck
#   The manual check that the controller can reach the router VM over the
#   host SSH relay: what scripts\Test-RouterAccess.ps1 does. Returns an exit
#   code so the script stays composable with shell pipelines.
#
#   READ-ONLY. It moves no state and repairs nothing.
#
#   Three exit codes, not two, so "the relay is broken" and "I could not
#   look" are never confused - they call for completely different actions:
#
#     0  healthy
#     1  the relay is BROKEN. The probe ran and reported a fault
#     2  the check COULD NOT RUN - the Infrastructure.Network.Windows floor
#        is not installed. Says nothing about the relay
#
#   Without the third code a missing module would report as a broken relay
#   and send an operator to repair host networking that was never at fault.
#
#   The configured relay is listed beside the verdict. On a failure the first
#   thing an operator wants is whether it is even pointed at the right
#   router; on a success it names WHICH router was reached, since the probe
#   alone only proves that something answered SSH.
#
#   Everything is written to the host, not the output stream: left there it
#   would join the exit code as this function's return value.
# ---------------------------------------------------------------------------

function Invoke-RouterAccessCheck {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        # Host-side listen port of the relay. Must match what
        # Set-RouterSshRelay laid; both default to 2222.
        [int] $ListenPort = 2222,

        # Budget for the TCP connect and the banner read.
        [int] $TimeoutSeconds = 5
    )

    $exitHealthy = 0
    $exitRelayBroken = 1
    $exitCheckCouldNotRun = 2

    $minimumVersion = Get-NetworkModuleMinimumVersion

    try {
        Import-Module `
            Infrastructure.Network.Windows `
            -MinimumVersion $minimumVersion `
            -ErrorAction Stop
    }
    catch {
        Write-Host ""

        Write-Host `
            "Cannot check the router SSH relay: Infrastructure.Network.Windows" `
            -ForegroundColor Yellow

        Write-Host `
            "$minimumVersion or later is not available. $($_.Exception.Message)" `
            -ForegroundColor Yellow

        Write-Host `
            "This says nothing about the relay itself - install the module" `
            -ForegroundColor Yellow

        Write-Host `
            "(hyper-v\ubuntu\PowerShell\Install-ModuleDependencies.ps1) and re-run." `
            -ForegroundColor Yellow

        return $exitCheckCouldNotRun
    }

    $rules = @(Get-NetshPortProxyRules -ErrorAction SilentlyContinue |
        Where-Object { $_.ListenPort -eq $ListenPort })

    if ($rules.Count -gt 0) {
        foreach ($rule in $rules) {

            Write-Host (
                "Relay configured: $($rule.ListenAddress):$($rule.ListenPort) " +
                "-> $($rule.ConnectAddress):$($rule.ConnectPort)") `
                -ForegroundColor Cyan
        }
    }
    else {
        Write-Host `
            "Relay configured: (no portproxy entry on port $ListenPort)" `
            -ForegroundColor Yellow
    }

    $result = Test-RouterSshRelay `
        -ListenPort $ListenPort `
        -TimeoutSeconds $TimeoutSeconds

    if ($result.Ok) {

        Write-Host `
            $result.Reason `
            -ForegroundColor Green

        return $exitHealthy
    }

    Write-Host ""

    Write-Host `
        "Router SSH relay FAILED at stage '$($result.Stage)'." `
        -ForegroundColor Red

    Write-Host `
        $result.Reason `
        -ForegroundColor Red

    Write-Host ""

    Write-Host `
        "Repair: .\scripts\Test-HostNetworkPreflight.ps1 -AutoRepair" `
        -ForegroundColor Yellow

    return $exitRelayBroken
}
