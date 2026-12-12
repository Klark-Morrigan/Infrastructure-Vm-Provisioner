<#
.SYNOPSIS
    Manual entry point for the host-side network preflight gate that
    provision.ps1 fires automatically before VM creation. Use this to
    sanity-check the host before kicking off a provisioner run, or
    after any host networking change (switch recreate, ICS toggle,
    Wi-Fi LAN change).

.DESCRIPTION
    A thin entry point: it loads the preflight functions and hands over to
    Invoke-HostNetworkPreflightCheck, which runs Assert-HostNetworkPreflight
    and turns its verdict into an exit code, so the script is composable
    with shell pipelines / CI.

    EXIT CODES. Three, not two, so "the host is broken" and "I could not
    look" are never confused - they call for completely different actions:

      0  the host passed every check
      1  the host is FAULTY. A check reported FAIL, or the relay could not
         be re-laid after a repair
      2  the preflight COULD NOT RUN - the Infrastructure.Network.Windows
         version it needs could not be installed, or the preflight broke
         before a verdict. Says nothing about the host

    Before the checks it installs the Infrastructure.Network.Windows version
    the provisioner requires, from PSGallery, when the host does not have it.
    A host that already has it makes no network call.

    Read-only by default. The WAN adapter is auto-detected on every run,
    since detecting it changes nothing. Under -AutoRepair the profile and
    ICS-DNS checks repair what they find, and after a clean run the
    controller -> router SSH relay (netsh portproxy + its firewall
    companion) is re-laid, because the ICS toggle regenerates the Internal
    vSwitch network and strands the persisted relay.

    Every default lives on Invoke-HostNetworkPreflightCheck; the parameters
    below state it.

.PARAMETER SwitchName
    External vSwitch name to inspect. Defaults to
    'ExternalSwitch-Shared' to match the provisioner's secret.json
    field; override when running against a custom-named switch.

.PARAMETER DnsProbeTarget
    Address the DNS-via-ICS check probes. Defaults to the address ICS
    gives the host; set empty to skip that check.

.PARAMETER WanAdapterName
    WAN-side (internet-facing) adapter: what the internet-route check
    compares against and what auto-repair toggles. Defaults to the
    wireless adapter that is Up; pass it to pin the name, such as on an
    Ethernet-WAN host.

.PARAMETER RouterAddress
    Router VM SSH endpoint on the Internal vSwitch, refreshed into the
    portproxy relay after an auto-repair. Defaults to the hardcoded
    Internal+ICS router static IP; set empty to skip the relay refresh.

.PARAMETER AutoRepair
    Enable the profile / ICS-DNS auto-repair and the post-repair relay
    refresh. OFF by default so the manual entry point is purely
    diagnostic.

.PARAMETER AllowInternetRouteFault
    Downgrade the internet-route check's FAIL to a WARN, for a host where
    that check is a false positive. The finding still prints.

.EXAMPLE
    .\scripts\Test-HostNetworkPreflight.ps1

.EXAMPLE
    .\scripts\Test-HostNetworkPreflight.ps1 -AutoRepair
#>

param(
    [string] $SwitchName,
    [string] $DnsProbeTarget,
    [string] $WanAdapterName,
    [string] $RouterAddress,
    [switch] $AutoRepair,
    [switch] $AllowInternetRouteFault
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot

$powerShellRoot = Join-Path $repoRoot 'hyper-v\ubuntu\PowerShell'

# Only the functions are loaded here.
# Invoke-HostNetworkPreflightCheck installs the one module it needs,
# so a failed install reaches the operator as an exit code and not a stack.
. (Join-Path $powerShellRoot 'common\modules\Import-ModuleInstallFunctions.ps1')
. (Join-Path $powerShellRoot 'common\network\preflight\Import-PreflightFunctions.ps1')

# Only what the operator typed is passed on, so each default has one home.
exit (Invoke-HostNetworkPreflightCheck @PSBoundParameters)
