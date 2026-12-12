BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Get-LoadedModuleLabel.ps1"

    function New-LoadedModuleRecord {
        param($Version)

        [PSCustomObject] @{
            Version = [Version] $Version
        }
    }
}

Describe 'Get-LoadedModuleLabel' {

    It 'joins the name and the loaded version' {

        # ARRANGE
        $expectedLabel = 'Some.Module 1.2.3'

        Mock Get-Module { New-LoadedModuleRecord -Version '1.2.3' }

        # ACT
        $actualLabel = Get-LoadedModuleLabel -Name 'Some.Module'

        # ASSERT
        $actualLabel | Should -Be $expectedLabel
    }

    It 'names the highest version when two are loaded' {

        # ARRANGE
        $expectedLabel = 'Some.Module 1.10.0'

        Mock Get-Module {
            New-LoadedModuleRecord -Version '1.9.0'
            New-LoadedModuleRecord -Version '1.10.0'
        }

        # ACT
        $actualLabel = Get-LoadedModuleLabel -Name 'Some.Module'

        # ASSERT
        $actualLabel | Should -Be $expectedLabel
    }

    It 'says so when the module is not loaded' {

        # ARRANGE
        $expectedLabel = 'Some.Module (not loaded)'

        Mock Get-Module { }

        # ACT
        $actualLabel = Get-LoadedModuleLabel -Name 'Some.Module'

        # ASSERT
        $actualLabel | Should -Be $expectedLabel
    }
}
