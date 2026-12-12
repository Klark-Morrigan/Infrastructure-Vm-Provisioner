BeforeAll {

    $preflight = "$PSScriptRoot\..\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network\preflight"

    # The finding builder and the error ID hold no decision of their own,
    # so the real ones run.
    . "$preflight\New-PreflightFinding.ps1"
    . "$preflight\Get-PreflightFailureErrorId.ps1"
    . "$preflight\Assert-PreflightFindings.ps1"

    function New-FindingList {
        param([object[]] $Finding)

        $list = [System.Collections.Generic.List[object]]::new()

        foreach ($f in $Finding) {
            $list.Add($f)
        }

        return , $list
    }
}

Describe 'Assert-PreflightFindings' {

    Context 'no FAIL findings' {

        It 'returns silently so callers do not have to branch' {

            # ARRANGE
            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'PASS' `
                    -Label 'switch exists'),
                (New-PreflightFinding `
                    -Status 'WARN' `
                    -Label 'switch type unusual'))

            # ACT / ASSERT
            { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Not -Throw
        }

        It 'returns silently on an empty accumulator' {

            # ARRANGE
            $findings = New-FindingList @()

            # ACT / ASSERT
            { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Not -Throw
        }
    }

    Context 'one or more FAIL findings' {

        It 'names the switch and the FAIL count' {

            # ARRANGE
            $expectedMessagePattern = "*'ExternalSwitch-Shared'*(1 FAIL)*"

            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'PASS' `
                    -Label 'switch exists'),
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'vNIC is Up' `
                    -Detail 'Status=Disabled.'))

            # ACT
            $actualError = { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'ExternalSwitch-Shared' } |
                Should -Throw -PassThru

            # ASSERT
            $actualError.Exception.Message | Should -BeLike $expectedMessagePattern
        }

        # The whole point of the accumulator: an operator gets the full
        # picture in one run instead of fixing and re-running N times.
        It 'consolidates every FAIL into one throw rather than stopping at the first' {

            # ARRANGE
            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'first thing' `
                    -Detail 'fix one'),
                (New-PreflightFinding `
                    -Status 'PASS' `
                    -Label 'fine thing'),
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'second thing' `
                    -Detail 'fix two'))

            # ACT
            $actualError = { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Throw -PassThru

            # ASSERT
            $actualError.Exception.Message | Should -BeLike '*2 FAIL*'
            $actualError.Exception.Message | Should -BeLike '*first thing*'
            $actualError.Exception.Message | Should -BeLike '*second thing*'
        }

        # Multi-line details (a verdict plus the commands that carry it out)
        # must survive intact; the bullet only prefixes the first line.
        It 'carries each finding''s Detail - the message is the remedy, not a count' {

            # ARRANGE
            $multiLineDetail = "Restart-Service SharedAccess`n        Restart-Computer"

            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'ICS DNS proxy answers' `
                    -Detail $multiLineDetail))

            # ACT
            $actualError = { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Throw -PassThru

            # ASSERT
            $actualError.Exception.Message | Should -BeLike '*Restart-Service SharedAccess*'
            $actualError.Exception.Message | Should -BeLike '*Restart-Computer*'
        }

        It 'ignores WARN - only FAIL aborts the run' {

            # ARRANGE
            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'WARN' `
                    -Label 'ICS host IP' `
                    -Detail 'Got 10.0.0.1.'),
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'route missing' `
                    -Detail 'no route'))

            # ACT
            $actualError = { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Throw -PassThru

            # ASSERT
            $actualError.Exception.Message | Should -BeLike '*1 FAIL*'
            $actualError.Exception.Message | Should -Not -BeLike '*ICS host IP*'
        }

        # The manual run reads this ID to tell a host that failed its checks
        # from a preflight that broke. Both arrive as a terminating error.
        It 'throws a record a caller can recognise as a check verdict' {

            # ARRANGE
            $expectedErrorId = 'HostNetworkPreflightFailed'

            $findings = New-FindingList @(
                (New-PreflightFinding `
                    -Status 'FAIL' `
                    -Label 'route missing' `
                    -Detail 'no route'))

            # ACT
            $actualError = { Assert-PreflightFindings `
                -Findings $findings `
                -SwitchName 'Sw' } |
                Should -Throw -PassThru

            # ASSERT
            $actualError.FullyQualifiedErrorId | Should -Be $expectedErrorId
        }
    }
}
