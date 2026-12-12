<#
.NOTES
    Do not run this file directly. Dot-source it:
        . "<repo>\hyper-v\ubuntu\PowerShell\common\modules\Import-ModuleInstallFunctions.ps1"
#>

# The one list of what installing the provisioner's modules needs,
# so a file added for one entry point cannot be missing for another.
#
# Paths hang off $PSScriptRoot and this file declares no variable of its own:
# it is dot-sourced, so anything it declared would stay behind in the caller.
#

. "$PSScriptRoot\..\config\Get-NetworkModuleMinimumVersion.ps1"

. "$PSScriptRoot\Get-LoadedModuleLabel.ps1"
. "$PSScriptRoot\Get-NewestInstalledModule.ps1"
. "$PSScriptRoot\Get-ProvisionerModuleRequirements.ps1"
. "$PSScriptRoot\Install-CommonPowerShellModule.ps1"
. "$PSScriptRoot\Install-NetworkModuleOrWarn.ps1"
. "$PSScriptRoot\Install-NuGetPackageProvider.ps1"
. "$PSScriptRoot\Install-PowerShellCommonWithRetry.ps1"
. "$PSScriptRoot\Install-ProvisionerModules.ps1"
