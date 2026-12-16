# PSAvoidOverwritingBuiltInCmdlets is suppressed file-wide:
# the BeforeAll stubs deliberately shadow Import-Module and Remove-Module,
# so the fake module records the tests hand over bind and no test loads or
# unloads a real module.
#
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidOverwritingBuiltInCmdlets', '',
    Justification = 'Test stubs deliberately shadow built-ins as a Pester mock seam')]
param()

BeforeAll {

    function Import-Module {
        [CmdletBinding()]
        param(
            $Name,
            [switch] $Force)
    }

    function Remove-Module {
        param(
            [Parameter(ValueFromPipeline)] $ModuleInfo,
            [switch] $Force)

        process { }
    }

    function Get-NewestInstalledModule { param($Name) }
    function Install-PowerShellCommonWithRetry { param($MinimumVersion) }
    function Get-LoadedModuleLabel { param($Name) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Install-CommonPowerShellModule.ps1"

    function New-ModuleRecord {
        param($Version)

        [PSCustomObject] @{
            Version = [Version] $Version
        }
    }
}

Describe 'Install-CommonPowerShellModule' {

    BeforeEach {

        Mock Write-Host { }
        Mock Import-Module { }
        Mock Remove-Module { }
        Mock Install-PowerShellCommonWithRetry { }

        Mock Get-LoadedModuleLabel {
            'Common.PowerShell 9.3.1' }

        Mock Get-NewestInstalledModule {
            New-ModuleRecord -Version '9.3.1' }

        Mock Get-Module {
            New-ModuleRecord -Version '9.3.1' }
    }

    It 'installs when Common.PowerShell is missing' {

        # ARRANGE
        $expectedLowestFloor = [Version] '9.3.1'

        # Missing on the first look, present once the install has run.
        $script:installedLookups = 0

        Mock Get-NewestInstalledModule {

            $script:installedLookups++

            if ($script:installedLookups -gt 1) {
                New-ModuleRecord -Version '9.3.1'
            }
        }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Install-PowerShellCommonWithRetry `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $MinimumVersion -ge $expectedLowestFloor
            }
    }

    # Below 9.3.1, a module another module's RequiredModules loaded
    # stays out of the provisioner's scope.
    It 'installs when the newest installed version is below 9.3.1' {

        # ARRANGE
        Mock Get-NewestInstalledModule {
            New-ModuleRecord -Version '9.3.0' }

        Mock Get-Module {
            New-ModuleRecord -Version '9.3.0' }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Install-PowerShellCommonWithRetry `
            -Times 1 `
            -Exactly
    }

    It 'installs nothing when 9.3.1 is already installed' {

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Install-PowerShellCommonWithRetry `
            -Times 0
    }

    It 'says what it installs' {

        # ARRANGE
        $expectedLine = 'Installing Common.PowerShell >= 9.3.1 from PSGallery ...'

        Mock Get-NewestInstalledModule {
            New-ModuleRecord -Version '9.3.0' }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    It 'imports the module when none is loaded' {

        # ARRANGE
        Mock Get-Module { }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Remove-Module `
            -Times 0

        Should -Invoke Import-Module `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Name -eq 'Common.PowerShell' `
                    -and $Force `
                    -and $ErrorAction -eq 'Stop'
            }
    }

    It 'leaves the session alone when the newest installed version alone is loaded' {

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Remove-Module `
            -Times 0

        Should -Invoke Import-Module `
            -Times 0
    }

    It 'unloads an older loaded version before importing' {

        # ARRANGE
        Mock Get-Module {
            New-ModuleRecord -Version '9.1.0' }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Remove-Module `
            -Times 1 `
            -Exactly

        Should -Invoke Import-Module `
            -Times 1 `
            -Exactly
    }

    # Two versions live at once make command resolution depend on load order,
    # even when one of them is the right one.
    It 'unloads both when two versions are loaded' {

        # ARRANGE
        Mock Get-Module {
            New-ModuleRecord -Version '9.1.0'
            New-ModuleRecord -Version '9.3.1'
        }

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Remove-Module `
            -Times 2 `
            -Exactly

        Should -Invoke Import-Module `
            -Times 1 `
            -Exactly
    }

    It 'logs the version it left loaded' {

        # ARRANGE
        $expectedLine = 'Module loaded: Common.PowerShell 9.3.1'

        # ACT
        Install-CommonPowerShellModule

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }
}
