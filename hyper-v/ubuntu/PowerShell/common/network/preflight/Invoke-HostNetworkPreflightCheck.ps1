<#
.NOTES
    Do not run this file directly. Dot-sourced by Import-PreflightFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Invoke-HostNetworkPreflightCheck
#   The manual run of the host network preflight: what
#   scripts\Test-HostNetworkPreflight.ps1 does. Returns an exit code, so the
#   script stays composable with shell pipelines and CI.
#
#   Three exit codes, not two, so "the host is broken" and "I could not
#   look" are never confused - they call for completely different actions:
#
#     0  the host passed every check
#     1  the host is FAULTY. A check reported FAIL, or the relay could not
#        be re-laid after a repair
#     2  the preflight COULD NOT RUN - the Infrastructure.Network.Windows
#        version it needs could not be installed, or it broke before a
#        verdict. Says nothing about the host
#
#   It installs that module itself rather than expecting it: this is run
#   before provision.ps1, when nothing else has yet brought the host up to
#   a version the provisioner raised.
#
#   Read-only unless -AutoRepair is given: an operator running it by hand may
#   have VMs alive that would lose their default route during an ICS toggle.
#
#   After a repair run it re-lays the controller -> router SSH relay. The ICS
#   toggle regenerates the Internal vSwitch network, which leaves the persisted
#   portproxy bound to the old one: the controller still reaches the host
#   listener, and the onward hop to the router dies. The re-lay is an
#   idempotent delete and re-add, so it is harmless when no toggle fired.
#
#   Whatever the preflight and the re-lay emit is piped to the console: left
#   on the output stream it would join the exit code as this function's
#   return value.
# ---------------------------------------------------------------------------

function Invoke-HostNetworkPreflightCheck {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        # Matches the provisioner config's externalSwitchName.
        [string] $SwitchName = 'ExternalSwitch-Shared',

        # Where the DNS-via-ICS check probes. Empty skips that check.
        [string] $DnsProbeTarget = (Get-IcsHostAddress),

        # Empty lets Resolve-WanAdapterName find the adapter.
        [string] $WanAdapterName,

        # The router VM's static address on the ICS network, where the relay
        # is re-laid after a repair. Empty skips the re-lay, for a host with
        # no router VM.
        [string] $RouterAddress = (Get-DefaultIcsRouterAddress),

        [switch] $AutoRepair,

        [switch] $AllowInternetRouteFault
    )

    $exitHostHealthy = 0
    $exitHostFaulty = 1
    $exitCheckCouldNotRun = 2

    if (-not (Install-NetworkModuleOrWarn -CheckSubject 'the host network')) {
        return $exitCheckCouldNotRun
    }

    try {

        $resolvedWanAdapterName = Resolve-WanAdapterName -WanAdapterName $WanAdapterName

        Assert-HostNetworkPreflight `
            -SwitchName $SwitchName `
            -DnsProbeTarget $DnsProbeTarget `
            -WanAdapterName $resolvedWanAdapterName `
            -NoAutoRepair:(-not $AutoRepair) `
            -AllowInternetRouteFault:$AllowInternetRouteFault |
            Out-Host
    }
    catch {

        $isCheckVerdict = $_.FullyQualifiedErrorId -eq (Get-PreflightFailureErrorId)

        if (-not $isCheckVerdict) {

            Write-CheckCouldNotRunNotice `
                -CheckName 'The host network preflight' `
                -ErrorRecord $_

            return $exitCheckCouldNotRun
        }

        Write-Host ""

        Write-Host `
            $_.Exception.Message `
            -ForegroundColor Red

        return $exitHostFaulty
    }

    if ($AutoRepair `
            -and $RouterAddress) {

        Write-Host ""

        Write-Host (
            "Refreshing controller -> router SSH relay (-> ${RouterAddress}:22) " +
            "after host-network repair ...") `
            -ForegroundColor Cyan

        try {

            Set-RouterSshRelay -ConnectAddress $RouterAddress |
                Out-Host
        }
        catch {

            # The checks passed, so this is a fault in the host, not a
            # preflight that could not look: the controller has no way to
            # the router until the relay is laid.
            Write-Host ""

            Write-Host `
                "The relay could not be re-laid: $($_.Exception.Message)" `
                -ForegroundColor Red

            return $exitHostFaulty
        }
    }

    Write-Host ""

    Write-Host `
        "Summary: host network preflight OK." `
        -ForegroundColor Green

    return $exitHostHealthy
}
