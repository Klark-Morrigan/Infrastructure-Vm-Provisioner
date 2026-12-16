# PSAvoidOverwritingBuiltInCmdlets is suppressed file-wide:
# the BeforeAll stubs deliberately shadow the two package provider cmdlets.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidOverwritingBuiltInCmdlets', '',
    Justification = 'Test stubs deliberately shadow built-ins as a Pester mock seam')]
param()

BeforeAll {

    # The real cmdlets load package providers to resolve their dynamic
    # parameters; these stand in for them so no test touches the machine.
    function Get-PackageProvider {
        [CmdletBinding()]
        param(
            $Name,
            [switch] $ListAvailable)
    }

    function Install-PackageProvider {
        param(
            $Name,
            $MinimumVersion,
            $Scope,
            [switch] $Force,
            [switch] $ForceBootstrap)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Install-NuGetPackageProvider.ps1"

    function New-ProviderRecord {
        param($Version)

        [PSCustomObject] @{
            Version = [Version] $Version
        }
    }
}

Describe 'Install-NuGetPackageProvider' {

    BeforeEach {

        Mock Write-Host { }
        Mock Install-PackageProvider { }
    }

    It 'installs the provider for the current user when it is missing' {

        # ARRANGE
        Mock Get-PackageProvider { }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Install-PackageProvider `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Name -eq 'NuGet' `
                    -and $MinimumVersion -eq [Version] '2.8.5.201' `
                    -and $Scope -eq 'CurrentUser' `
                    -and $Force `
                    -and $ForceBootstrap
            }
    }

    It 'installs the provider when the newest installed one is too old' {

        # ARRANGE
        Mock Get-PackageProvider {
            New-ProviderRecord -Version '2.8.5.100'
            New-ProviderRecord -Version '2.8.5.200'
        }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Install-PackageProvider `
            -Times 1 `
            -Exactly
    }

    It 'installs nothing when the lowest accepted version is present' {

        # ARRANGE
        Mock Get-PackageProvider { New-ProviderRecord -Version '2.8.5.201' }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Install-PackageProvider `
            -Times 0
    }

    # An old copy beside a new one must not trigger a download.
    It 'installs nothing when any installed version is new enough' {

        # ARRANGE
        Mock Get-PackageProvider {
            New-ProviderRecord -Version '2.8.5.100'
            New-ProviderRecord -Version '3.0.0.1'
        }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Install-PackageProvider `
            -Times 0
    }

    It 'says what it installs' {

        # ARRANGE
        $expectedLine = 'Installing the NuGet package provider >= 2.8.5.201 ...'

        Mock Get-PackageProvider { }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    It 'stays silent when there is nothing to install' {

        # ARRANGE
        Mock Get-PackageProvider { New-ProviderRecord -Version '2.8.5.201' }

        # ACT
        Install-NuGetPackageProvider

        # ASSERT
        Should -Invoke Write-Host `
            -Times 0
    }
}
