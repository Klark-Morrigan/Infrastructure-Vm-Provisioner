BeforeAll {

    $script:repoRoot = Resolve-Path "$PSScriptRoot\..\..\..\.."

    . "$script:repoRoot\hyper-v\ubuntu\PowerShell\common\config\Get-NetworkModuleMinimumVersion.ps1"
}

Describe 'Get-NetworkModuleMinimumVersion' {

    # Below 1.7.0 the relay's firewall rule admits a range public networks hand
    # out. A downgrade would not break the load graph - it would quietly put the
    # router's SSH within reach of whatever network the host joins.
    It 'is at least 1.7.0' {

        # ARRANGE
        $expectedLowestFloor = [version] '1.7.0'

        # ACT
        $actualFloor = [version] (Get-NetworkModuleMinimumVersion)

        # ASSERT
        $actualFloor | Should -BeGreaterOrEqual $expectedLowestFloor
    }

    It 'returns a single version string' {

        # ARRANGE
        $expectedPattern = '^\d+\.\d+\.\d+$'

        # ACT
        $actualFloor = @(Get-NetworkModuleMinimumVersion)

        # ASSERT
        $actualFloor.Count | Should -Be 1
        $actualFloor[0] | Should -Match $expectedPattern
    }

    # One source only helps while every script reads it. A literal version
    # beside the module's name in any of them is the drift this exists to stop.
    It 'is the only place <Script> states the floor' -ForEach @(
        @{ Script = 'hyper-v\ubuntu\PowerShell\Install-ModuleDependencies.ps1' }
        @{ Script = 'hyper-v\ubuntu\Ansible\ops\Stage-ToolchainArtifacts.ps1' }
        @{ Script = 'hyper-v\ubuntu\PowerShell\common\network\Invoke-RouterAccessCheck.ps1' }
    ) {

        # ARRANGE
        $literalFloorPattern = "(?s)Infrastructure\.Network\.Windows'?\s*``?\s*-MinimumVersion\s+'?\d+\.\d+\.\d+"

        # ACT
        $actualText = Get-Content -Path (Join-Path $script:repoRoot $Script) -Raw

        # ASSERT
        $actualText | Should -Match 'Get-NetworkModuleMinimumVersion'
        $actualText | Should -Not -Match $literalFloorPattern
    }
}
