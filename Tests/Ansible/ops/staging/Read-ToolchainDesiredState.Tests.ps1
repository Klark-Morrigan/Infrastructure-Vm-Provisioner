BeforeAll {

    function Read-VmProvisionerConfig { param($SecretSuffix) }
    function ConvertTo-PerVmToolchainConfig { param($VmConfigs) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging\Read-ToolchainDesiredState.ps1"
}

Describe 'Read-ToolchainDesiredState' {

    BeforeEach {

        Mock Test-Path { $true }
        Mock Get-Content { '{}' }
        Mock Read-VmProvisionerConfig { }
        Mock ConvertTo-PerVmToolchainConfig { }
    }

    It 'refuses a call that names neither source' {

        # ARRANGE
        $expectedMessage =
            'Stage-ToolchainArtifacts: supply exactly one of ' +
            '-ToolchainsConfigPath or -SecretSuffix.'

        # ACT
        $actualError = { Read-ToolchainDesiredState } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message | Should -Be $expectedMessage
    }

    # Two sources could disagree, and nothing says which one would win.
    It 'refuses a call that names both sources' {

        # ARRANGE
        $expectedMessage =
            'Stage-ToolchainArtifacts: supply exactly one of ' +
            '-ToolchainsConfigPath or -SecretSuffix.'

        # ACT
        $actualError = { Read-ToolchainDesiredState `
            -ConfigPath 'C:\toolchains.json' `
            -Suffix 'Production' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be $expectedMessage

        Should -Invoke Read-VmProvisionerConfig `
            -Times 0
    }

    It 'names the config file when it does not exist' {

        # ARRANGE
        $expectedMessage =
            "Stage-ToolchainArtifacts: config file 'C:\toolchains.json' not found."

        Mock Test-Path { $false }

        # ACT
        $actualError = { Read-ToolchainDesiredState -ConfigPath 'C:\toolchains.json' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message | Should -Be $expectedMessage
    }

    It 'returns the per-host map a config file holds, without reading the vault' {

        # ARRANGE
        $expectedJdkVersions = @('21')

        Mock Get-Content { '{ "node-01": { "jdk_versions": ["21"] } }' }

        # ACT
        $actualState = Read-ToolchainDesiredState -ConfigPath 'C:\toolchains.json'

        # ASSERT
        $actualState.'node-01'.jdk_versions |
            Should -Be $expectedJdkVersions

        Should -Invoke Get-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $LiteralPath -eq 'C:\toolchains.json' `
                    -and $Raw
            }

        Should -Invoke Read-VmProvisionerConfig `
            -Times 0
    }

    # The vault is the same secret the inventory is read from, so the
    # toolchains and the hosts they go to cannot drift apart.
    It 'reads the vault by suffix and returns its per-host projection' {

        # ARRANGE
        $expectedState = 'the projected per-host map'

        Mock Read-VmProvisionerConfig {
            [PSCustomObject] @{
                vmName = 'node-01' } }

        Mock ConvertTo-PerVmToolchainConfig {
            'the projected per-host map' }

        # ACT
        $actualState = Read-ToolchainDesiredState -Suffix 'Production'

        # ASSERT
        $actualState |
            Should -Be $expectedState

        Should -Invoke Read-VmProvisionerConfig `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $SecretSuffix -eq 'Production'
            }

        Should -Invoke ConvertTo-PerVmToolchainConfig `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $VmConfigs.vmName -eq 'node-01'
            }
    }
}
