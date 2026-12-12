BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\power\Write-FleetPowerOnReport.ps1"

    function New-PowerOnResult {
        param(
            $Transitions = @(),
            $Failed = @())

        [PSCustomObject] @{
            Transitions = $Transitions
            Failed = $Failed
        }
    }
}

Describe 'Write-FleetPowerOnReport' {

    BeforeEach {

        Mock Write-Host { }
    }

    It 'prints each VM''s state before power-on and what was done' {

        # ARRANGE
        $expectedLine = '  router-prod: Off -> Started'

        $transition = [PSCustomObject] @{
            VmName = 'router-prod'
            EntryState = 'Off'
            Action = 'Started'
        }

        # ACT
        Write-FleetPowerOnReport -PowerOn (New-PowerOnResult -Transitions @($transition))

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    It 'prints each failed VM with its reason, in red' {

        # ARRANGE
        $expectedLine = '  wl-a: power-on FAILED - not enough memory'

        $failure = [PSCustomObject] @{
            VmName = 'wl-a'
            Reason = 'not enough memory'
        }

        # ACT
        Write-FleetPowerOnReport -PowerOn (New-PowerOnResult -Failed @($failure))

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine `
                    -and $ForegroundColor -eq 'Red'
            }
    }

    It 'prints only the leading blank line for an empty fleet' {

        # ACT
        Write-FleetPowerOnReport -PowerOn (New-PowerOnResult)

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly
    }
}
