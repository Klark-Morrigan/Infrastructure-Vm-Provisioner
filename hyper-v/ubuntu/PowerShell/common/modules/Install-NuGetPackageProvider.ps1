<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Install-NuGetPackageProvider
#
#   Installs the NuGet package provider when it is missing or too old.
#
#   PowerShellGet downloads from PSGallery through it,
#   so a cold machine needs it before the first Install-Module.
# ---------------------------------------------------------------------------

function Install-NuGetPackageProvider {
    [CmdletBinding()]
    param()

    # The lowest version PowerShellGet accepts.
    $minimumVersion = [Version] '2.8.5.201'

    $installedProvider = Get-PackageProvider `
        -Name NuGet `
        -ListAvailable `
        -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if ($installedProvider `
            -and $installedProvider.Version -ge $minimumVersion) {

        return
    }

    Write-Host `
        "Installing the NuGet package provider >= $minimumVersion ..." `
        -ForegroundColor Cyan

    Install-PackageProvider `
        -Name NuGet `
        -MinimumVersion $minimumVersion `
        -Scope CurrentUser `
        -Force `
        -ForceBootstrap |
        Out-Null
}
