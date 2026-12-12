<#
.SYNOPSIS
    Installs and imports every PowerShell module the Infrastructure-Vm-Provisioner
    entry-point scripts need.

.DESCRIPTION
    Dot-sourced once by each entry point (provision.ps1, deprovision.ps1, ...),
    so none of them repeats the install block.

    It loads the install functions and installs every module.
    An entry point that needs fewer dot-sources
    common\modules\Import-ModuleInstallFunctions.ps1 instead and names them
    to Install-ProvisionerModules.

    Which modules, at which versions, and why:
    Get-ProvisionerModuleRequirements and Install-CommonPowerShellModule,
    both under common\modules.

.NOTES
    Setup-secrets.ps1 is responsible for the encrypted SecretStore vault and
    its provider modules; that side of the world is not duplicated here.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\common\modules\Import-ModuleInstallFunctions.ps1"

Install-ProvisionerModules
