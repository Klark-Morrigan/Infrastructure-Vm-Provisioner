BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging\Get-ToolchainArrayField.ps1"
}

Describe 'Get-ToolchainArrayField' {

    It 'returns the values of a field that holds several' {

        # ARRANGE
        $expectedValues = @('17', '21')

        $config = [PSCustomObject] @{
            jdk_versions = @('17', '21')
        }

        # ACT
        $actualValues = Get-ToolchainArrayField `
            -Config $config `
            -Name 'jdk_versions'

        # ASSERT
        $actualValues | Should -Be $expectedValues
    }

    # A one-element section that came back as a bare string would be walked
    # character by character by the caller's loop.
    It 'keeps a single value as a one-element array' {

        # ARRANGE
        $config = [PSCustomObject] @{
            jdk_versions = @('21')
        }

        # ACT
        $actualValues = Get-ToolchainArrayField `
            -Config $config `
            -Name 'jdk_versions'

        # ASSERT
        , $actualValues | Should -BeOfType [array]
        $actualValues.Count | Should -Be 1
        $actualValues[0] | Should -Be '21'
    }

    # A host that names no toolchain of a kind stages nothing of that kind.
    It 'returns an empty array for a field the config does not have' {

        # ARRANGE
        $config = [PSCustomObject] @{
            jdk_versions = @('21')
        }

        # ACT
        $actualValues = Get-ToolchainArrayField `
            -Config $config `
            -Name 'dotnet_sdk_versions'

        # ASSERT
        , $actualValues | Should -BeOfType [array]
        $actualValues.Count | Should -Be 0
    }

    It 'returns an empty array for a field set to null' {

        # ARRANGE
        $config = [PSCustomObject] @{
            jdk_versions = $null
        }

        # ACT
        $actualValues = Get-ToolchainArrayField `
            -Config $config `
            -Name 'jdk_versions'

        # ASSERT
        , $actualValues | Should -BeOfType [array]
        $actualValues.Count | Should -Be 0
    }
}
