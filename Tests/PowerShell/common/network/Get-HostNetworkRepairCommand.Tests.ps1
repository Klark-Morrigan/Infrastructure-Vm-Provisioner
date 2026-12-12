BeforeAll {

    $script:repoRoot = Resolve-Path "$PSScriptRoot\..\..\..\.."

    . "$script:repoRoot\hyper-v\ubuntu\PowerShell\common\network\Get-HostNetworkRepairCommand.ps1"
}

Describe 'Get-HostNetworkRepairCommand' {

    # Every report of a broken relay ends with this command.
    # A script moved without it would leave them all naming a dead path.
    It 'names a script that exists, relative to the repo root' {

        # ARRANGE
        $scriptPathPattern = '^\.\\\S+\.ps1'

        # ACT
        $actualCommand = Get-HostNetworkRepairCommand

        $actualScriptPath = [regex]::Match(
            $actualCommand,
            $scriptPathPattern).
            Value

        # ASSERT
        $actualScriptPath | Should -Not -BeNullOrEmpty

        Join-Path `
            $script:repoRoot `
            $actualScriptPath |
            Should -Exist
    }

    # Without the switch the script only reports, and repairs nothing.
    It 'asks for the repair' {

        # ACT
        $actualCommand = Get-HostNetworkRepairCommand

        # ASSERT
        $actualCommand | Should -BeLike '* -AutoRepair'
    }
}
