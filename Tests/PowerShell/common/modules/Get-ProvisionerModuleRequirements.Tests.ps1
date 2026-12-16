BeforeAll {

    function Get-NetworkModuleMinimumVersion { }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Get-ProvisionerModuleRequirements.ps1"
}

Describe 'Get-ProvisionerModuleRequirements' {

    BeforeEach {

        Mock Get-NetworkModuleMinimumVersion { '9.9.9' }
    }

    It 'lists the modules in install order' {

        # ARRANGE
        $expectedNames = @(
            'Infrastructure.HyperV'
            'Infrastructure.Network.Windows'
            'Infrastructure.Wsl'
            'Posh-SSH'
            'Infrastructure.Secrets')

        # ACT
        $actualRequirements = @(Get-ProvisionerModuleRequirements)

        # ASSERT
        $actualRequirements.ModuleName | Should -Be $expectedNames
    }

    # A version written here as well would let this list and the manual
    # checks ask for different releases of the same module.
    It 'takes the network module''s version from the shared source' {

        # ARRANGE
        $expectedVersion = '9.9.9'

        # ACT
        $actualRequirement = Get-ProvisionerModuleRequirements |
            Where-Object ModuleName -eq 'Infrastructure.Network.Windows'

        # ASSERT
        $actualRequirement.MinimumVersion | Should -Be $expectedVersion
    }

    # Below 1.3.0 the module has no Test-VmSshCredential, and create-vm.ps1
    # would fail at the router credential gate rather than at load.
    It 'requires Infrastructure.HyperV 1.3.0 or later' {

        # ARRANGE
        $expectedLowestFloor = [Version] '1.3.0'

        # ACT
        $actualRequirement = Get-ProvisionerModuleRequirements |
            Where-Object ModuleName -eq 'Infrastructure.HyperV'

        # ASSERT
        [Version] $actualRequirement.MinimumVersion |
            Should -BeGreaterOrEqual $expectedLowestFloor
    }

    # Posh-SSH is loaded for one DLL it bundles, which every release carries.
    It 'states no version for Posh-SSH' {

        # ACT
        $actualRequirement = Get-ProvisionerModuleRequirements |
            Where-Object ModuleName -eq 'Posh-SSH'

        # ASSERT
        $actualRequirement.MinimumVersion | Should -BeNullOrEmpty
    }
}
