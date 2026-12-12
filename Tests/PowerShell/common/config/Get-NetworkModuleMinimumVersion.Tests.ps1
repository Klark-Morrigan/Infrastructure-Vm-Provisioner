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
    #
    # Every production script is read, not a list of the ones known to load
    # the module: the script that drifts is the one nobody thought to list.
    #
    # The pattern takes both ways of pairing the two: as a command's
    # -MinimumVersion parameter and as a MinimumVersion entry in a table.
    It 'is the only place a production script states the floor' {

        # ARRANGE
        $literalFloorPattern =
            "(?s)Infrastructure\.Network\.Windows'?\s*``?\s*-?MinimumVersion\s*=?\s*'?\d+\.\d+\.\d+"

        $productionFolders = @(
            'hyper-v'
            'scripts')

        # ACT
        $actualOffenders = @($productionFolders |
            ForEach-Object {
                Get-ChildItem `
                    -Path (Join-Path $script:repoRoot $_) `
                    -Filter '*.ps1' `
                    -Recurse
            } |
            Where-Object { (Get-Content -Path $_.FullName -Raw) -match $literalFloorPattern } |
            ForEach-Object Name)

        # ASSERT
        $actualOffenders | Should -BeNullOrEmpty
    }
}
