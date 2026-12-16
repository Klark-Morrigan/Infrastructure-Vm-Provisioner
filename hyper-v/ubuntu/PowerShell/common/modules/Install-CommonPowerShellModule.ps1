<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Install-CommonPowerShellModule
#
#   Installs Common.PowerShell when it is missing or too old, then loads the
#   newest installed version as the only one in the session.
#
#   It goes first because it supplies Invoke-ModuleInstall,
#   which installs every other module the provisioner needs.
# ---------------------------------------------------------------------------

function Install-CommonPowerShellModule {
    [CmdletBinding()]
    param()

    $moduleName = 'Common.PowerShell'

    # In 9.3.1, Invoke-ModuleInstall loads a module into this script's scope
    # even when another module's RequiredModules already loaded it:
    # Infrastructure.Network.Windows loads Infrastructure.Wsl that way.
    #
    # Export-PhaseTimingTreeIfRequested, which provision.ps1 calls, ships in 9.3.0.
    #
    $minimumVersion = [Version] '9.3.1'

    $installedModule = Get-NewestInstalledModule -Name $moduleName

    if (-not $installedModule `
            -or $installedModule.Version -lt $minimumVersion) {

        Write-Host `
            "Installing $moduleName >= $minimumVersion from PSGallery ..." `
            -ForegroundColor Cyan

        Install-PowerShellCommonWithRetry -MinimumVersion $minimumVersion

        $installedModule = Get-NewestInstalledModule -Name $moduleName
    }

    # Two versions live at once make command resolution depend on load order,
    # so anything but the newest installed version alone is unloaded first.
    $loadedModules = @(Get-Module -Name $moduleName)

    $isNewestAloneLoaded = $loadedModules.Count -eq 1 `
        -and $loadedModules[0].Version -eq $installedModule.Version

    if (-not $isNewestAloneLoaded) {

        if ($loadedModules.Count -gt 0) {
            $loadedModules | Remove-Module -Force
        }

        Import-Module `
            $moduleName `
            -Force `
            -ErrorAction Stop
    }

    Write-Host `
        "Module loaded: $(Get-LoadedModuleLabel -Name $moduleName)" `
        -ForegroundColor DarkGray
}
