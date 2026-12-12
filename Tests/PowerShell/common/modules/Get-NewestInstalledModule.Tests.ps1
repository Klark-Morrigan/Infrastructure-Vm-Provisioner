BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Get-NewestInstalledModule.ps1"

    function New-InstalledModuleRecord {
        param($Version)

        [PSCustomObject] @{
            Version = [Version] $Version
        }
    }
}

Describe 'Get-NewestInstalledModule' {

    # 1.10.0 sorts below 1.9.0 as text, so this also pins the comparison to
    # versions.
    It 'returns the highest of several installed versions' {

        # ARRANGE
        $expectedVersion = [Version] '1.10.0'

        Mock Get-Module {
            New-InstalledModuleRecord -Version '1.9.0'
            New-InstalledModuleRecord -Version '1.10.0'
            New-InstalledModuleRecord -Version '1.2.0'
        }

        # ACT
        $actualModule = Get-NewestInstalledModule -Name 'Some.Module'

        # ASSERT
        $actualModule.Version | Should -Be $expectedVersion
    }

    It 'returns nothing when the module is not installed' {

        # ARRANGE
        Mock Get-Module { }

        # ACT
        $actualModule = Get-NewestInstalledModule -Name 'Some.Module'

        # ASSERT
        $actualModule | Should -BeNullOrEmpty
    }

    It 'asks for the installed copies of the named module' {

        # ARRANGE
        Mock Get-Module { }

        # ACT
        Get-NewestInstalledModule -Name 'Some.Module'

        # ASSERT
        Should -Invoke Get-Module `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ListAvailable `
                    -and $Name -eq 'Some.Module'
            }
    }
}
