BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\ssh\Write-FleetReadinessReport.ps1"

    function New-VmReadiness {
        param(
            $VmName,
            $Status,
            [bool] $IsReady = $false,
            [bool] $HasPowerOnFailed = $false)

        [PSCustomObject] @{
            VmName = $VmName
            Status = $Status
            IsReady = $IsReady
            HasPowerOnFailed = $HasPowerOnFailed
        }
    }
}

Describe 'Write-FleetReadinessReport' {

    BeforeEach {

        Mock Write-Host { }
    }

    It 'prints each VM with its status' {

        # ARRANGE
        $vmReadiness = @(
            New-VmReadiness `
                -VmName 'router-prod' `
                -Status 'Ready' `
                -IsReady $true
            New-VmReadiness `
                -VmName 'wl-a' `
                -Status 'Unreachable (router not ready)')

        # ACT
        Write-FleetReadinessReport -VmReadiness $vmReadiness

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq 'router-prod: Ready'
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq 'wl-a: Unreachable (router not ready)'
            }
    }

    # A VM held back by its router is one more VM that is not Ready,
    # so it counts with the unreachable ones.
    It 'counts every VM that is neither Ready nor failed to power on as Unreachable' {

        # ARRANGE
        $expectedLine = 'Ready: 1, Unreachable: 2, Power-on failed: 1'

        $vmReadiness = @(
            New-VmReadiness `
                -VmName 'router-prod' `
                -Status 'Ready' `
                -IsReady $true
            New-VmReadiness `
                -VmName 'wl-a' `
                -Status 'Unreachable'
            New-VmReadiness `
                -VmName 'wl-b' `
                -Status 'Unreachable (router not ready)'
            New-VmReadiness `
                -VmName 'wl-c' `
                -Status 'Power-on failed' `
                -HasPowerOnFailed $true)

        # ACT
        Write-FleetReadinessReport -VmReadiness $vmReadiness

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    # Under strict mode one match out of a filter is a bare object, not a list.
    It 'counts a single Ready VM as one' {

        # ARRANGE
        $expectedLine = 'Ready: 1, Unreachable: 0, Power-on failed: 0'

        $vmReadiness = @(
            New-VmReadiness `
                -VmName 'router-prod' `
                -Status 'Ready' `
                -IsReady $true)

        # ACT
        Write-FleetReadinessReport -VmReadiness $vmReadiness

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    It 'reports all zeros for an empty fleet' {

        # ARRANGE
        $expectedLine = 'Ready: 0, Unreachable: 0, Power-on failed: 0'

        # ACT
        Write-FleetReadinessReport -VmReadiness @()

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }
}
