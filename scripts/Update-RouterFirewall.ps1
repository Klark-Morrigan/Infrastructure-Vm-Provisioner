<#
.SYNOPSIS
    Brings a running router VM's firewall up to the ruleset the provisioner
    currently builds, without rebuilding the VM.

.DESCRIPTION
    A router VM gets its nftables ruleset from its cloud-init seed, which only
    runs when the VM is created. When the ruleset changes, a router that is
    already running keeps the old one, and the router readiness check then
    fails on it. Run this to update such a router in place.

    For every router in the config it:

      1. builds the ruleset from the router's own config entry;
      2. stages it on the router and has nft check it without loading it;
      3. keeps the live file as /etc/nftables.conf.bak and loads the new one;
      4. runs the same readiness check provisioning ends with.

    A ruleset the router's nft rejects never replaces the live file, and nft
    loads a file as one transaction, so a failed run leaves the running rules
    as they were.

    Resolves credentials from the SecretManagement vault entry the provisioner
    already reads (default secret name 'VmProvisionerConfig', suffixed by
    -SecretSuffix to match the provision.ps1 / deprovision.ps1 convention).

.PARAMETER SecretSuffix
    Suffix appended to 'VmProvisionerConfig' to form the secret name.

.PARAMETER VmName
    Update only this router. Omit to update every router in the config.

.EXAMPLE
    .\scripts\Update-RouterFirewall.ps1 -SecretSuffix '-Production'

.EXAMPLE
    .\scripts\Update-RouterFirewall.ps1 -SecretSuffix '-E2E' -VmName router-e2e
#>

param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $SecretSuffix,

    [string] $VmName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$ubuntu = Join-Path $repoRoot 'hyper-v\ubuntu\PowerShell'

# Install-ModuleDependencies.ps1 is a script BODY, not a function:
# dot-sourcing it installs and imports the modules into this scope.
. (Join-Path $ubuntu 'Install-ModuleDependencies.ps1')

. (Join-Path $ubuntu 'common\config\Read-VmProvisionerConfig.ps1')
. (Join-Path $ubuntu 'common\config\ConvertFrom-VmConfigJson.ps1')
. (Join-Path $ubuntu 'common\config\Test-RouterUsesExternalDhcp.ps1')
. (Join-Path $ubuntu 'up\seed\Get-RouterManagementAddress.ps1')
. (Join-Path $ubuntu 'up\seed\New-RouterNftablesConf.ps1')
. (Join-Path $ubuntu 'up\post\Assert-RouterReady.ps1')
. (Join-Path $ubuntu 'common\network\Update-RouterFirewallRuleset.ps1')
. (Join-Path $ubuntu 'common\network\Invoke-RouterFirewallUpdate.ps1')

# Only what the operator typed is passed on, so each default has one home.
Invoke-RouterFirewallUpdate @PSBoundParameters

Write-Host ""
Write-Host "Router firewall is up to date." -ForegroundColor Green
