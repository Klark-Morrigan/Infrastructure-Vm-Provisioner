BeforeAll {

    function Get-ProvisionerModuleRequirements { }
    function Install-NuGetPackageProvider { }
    function Install-CommonPowerShellModule { }
    function Get-LoadedModuleLabel { param($Name) }

    function Invoke-ModuleInstall {
        param(
            $ModuleName,
            $MinimumVersion)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Install-ProvisionerModules.ps1"

    function New-Requirement {
        param(
            $ModuleName,
            $MinimumVersion)

        [PSCustomObject] @{
            ModuleName = $ModuleName
            MinimumVersion = $MinimumVersion
        }
    }
}

Describe 'Install-ProvisionerModules' {

    BeforeEach {

        $script:stepsInOrder = [System.Collections.Generic.List[string]]::new()

        Mock Write-Host { }
        Mock Get-LoadedModuleLabel { "$Name 1.0.0" }

        Mock Install-NuGetPackageProvider { $script:stepsInOrder.Add('NuGet') }
        Mock Install-CommonPowerShellModule { $script:stepsInOrder.Add('Common.PowerShell') }
        Mock Invoke-ModuleInstall { $script:stepsInOrder.Add($ModuleName) }

        Mock Get-ProvisionerModuleRequirements {

            New-Requirement `
                -ModuleName 'First.Module' `
                -MinimumVersion '1.0.0'

            New-Requirement `
                -ModuleName 'Second.Module' `
                -MinimumVersion '2.0.0'

            New-Requirement `
                -ModuleName 'Unversioned.Module' `
                -MinimumVersion $null
        }
    }

    # Invoke-ModuleInstall comes from Common.PowerShell, and Install-Module
    # needs the NuGet provider, so neither can come later.
    It 'installs the provider, then Common.PowerShell, then every listed module' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'NuGet'
            'Common.PowerShell'
            'First.Module'
            'Second.Module'
            'Unversioned.Module')

        # ACT
        Install-ProvisionerModules

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'installs each module at the version the list states' {

        # ACT
        Install-ProvisionerModules

        # ASSERT
        Should -Invoke Invoke-ModuleInstall `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ModuleName -eq 'First.Module' `
                    -and $MinimumVersion -eq '1.0.0'
            }

        Should -Invoke Invoke-ModuleInstall `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ModuleName -eq 'Second.Module' `
                    -and $MinimumVersion -eq '2.0.0'
            }
    }

    # An empty -MinimumVersion would not bind to Invoke-ModuleInstall's
    # [Version] parameter.
    It 'passes no version for a module that states none' {

        # ACT
        Install-ProvisionerModules

        # ASSERT
        Should -Invoke Invoke-ModuleInstall `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ModuleName -eq 'Unversioned.Module' `
                    -and -not $PSBoundParameters.ContainsKey('MinimumVersion')
            }
    }

    It 'installs only the named module, still after Common.PowerShell' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'NuGet'
            'Common.PowerShell'
            'Second.Module')

        # ACT
        Install-ProvisionerModules -ModuleName 'Second.Module'

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'installs several named modules in the list''s order' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'NuGet'
            'Common.PowerShell'
            'First.Module'
            'Unversioned.Module')

        # ACT
        Install-ProvisionerModules -ModuleName 'Unversioned.Module', 'First.Module'

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    # A typo must not pass as "nothing to install".
    It 'refuses a name the list does not hold, before installing anything' {

        # ARRANGE
        $expectedMessage =
            'Install-ProvisionerModules: not a module the provisioner ' +
            'installs: Typo.Module.'

        # ACT
        $actualError = { Install-ProvisionerModules `
            -ModuleName 'First.Module', 'Typo.Module' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be $expectedMessage

        $script:stepsInOrder.Count |
            Should -Be 0
    }

    It 'logs the version of each module it loaded' {

        # ACT
        Install-ProvisionerModules -ModuleName 'Second.Module'

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq 'Module loaded: Second.Module 1.0.0'
            }
    }
}
