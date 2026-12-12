<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Install-ProvisionerModules
#
#   Installs and loads the modules the provisioner needs, each at the version
#   Get-ProvisionerModuleRequirements states.
#
#   -ModuleName narrows it to the modules an entry point uses.
#   A manual check that needs one module should not wait on the load of five.
#
#   Common.PowerShell is always installed first, whatever is asked for:
#   the installs themselves run through it.
#
#   A host that already has the versions makes no network call.
# ---------------------------------------------------------------------------

function Install-ProvisionerModules {
    [CmdletBinding()]
    param(
        # Names from Get-ProvisionerModuleRequirements.
        # Left out, every module in that list is installed.
        #
        # The default is an empty list rather than nothing:
        # piped onward, nothing would arrive as one empty name.
        #
        [string[]] $ModuleName = @()
    )

    $requirements = @(Get-ProvisionerModuleRequirements)

    $unknownNames = @($ModuleName |
        Where-Object { $_ -notin $requirements.ModuleName })

    if ($unknownNames.Count -gt 0) {

        throw (
            "Install-ProvisionerModules: not a module the provisioner " +
            "installs: $($unknownNames -join ', ').")
    }

    $selectedRequirements = $ModuleName `
        ? @($requirements | Where-Object { $_.ModuleName -in $ModuleName }) `
        : $requirements

    Install-NuGetPackageProvider

    Install-CommonPowerShellModule

    foreach ($requirement in $selectedRequirements) {

        $installArguments = @{
            ModuleName = $requirement.ModuleName
        }

        if ($requirement.MinimumVersion) {
            $installArguments.MinimumVersion = $requirement.MinimumVersion
        }

        Invoke-ModuleInstall @installArguments

        Write-Host `
            "Module loaded: $(Get-LoadedModuleLabel -Name $requirement.ModuleName)" `
            -ForegroundColor DarkGray
    }
}
