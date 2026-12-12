BeforeAll {

    # Supplied by Infrastructure.Network.Windows at run time.
    function Test-RouterSshRelay { }

    $net = "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network"

    # A constant with no decision in it, so the real reader runs.
    . "$net\Get-HostNetworkRepairCommand.ps1"

    . "$net\Test-FleetRouterRelay.ps1"

    function New-VmReadiness {
        param([bool] $IsReady)

        [PSCustomObject] @{
            VmName = 'router-prod'
            IsReady = $IsReady
        }
    }

    function New-RelayResult {
        param(
            [bool] $IsOk,
            $Reason)

        [PSCustomObject] @{
            Ok = $IsOk
            Reason = $Reason
        }
    }
}

Describe 'Test-FleetRouterRelay' {

    BeforeEach {

        Mock Write-Host { }

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $true `
                -Reason 'SSH relay healthy' }
    }

    It 'probes the relay and answers healthy when it works' {

        # ACT
        $actualIsHealthy = Test-FleetRouterRelay `
            -VmReadiness @(New-VmReadiness -IsReady $true) `
            -HasRoutedEnvironment $true

        # ASSERT
        $actualIsHealthy |
            Should -BeTrue

        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq '  [OK] SSH relay healthy'
            }
    }

    # The failure every Ansible flow would meet as an opaque UNREACHABLE.
    It 'answers broken, with the reason and the repair, when the relay fails' {

        # ARRANGE
        $expectedRepairLine = '  Repair: .\hyper-v\ubuntu\PowerShell\Test-HostNetworkPreflight.ps1 -AutoRepair'

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $false `
                -Reason 'no SSH banner arrived' }

        # ACT
        $actualIsHealthy = Test-FleetRouterRelay `
            -VmReadiness @(New-VmReadiness -IsReady $true) `
            -HasRoutedEnvironment $true

        # ASSERT
        $actualIsHealthy |
            Should -BeFalse

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq '  [FAIL] no SSH banner arrived'
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedRepairLine
            }
    }

    # A fleet with no router lays no relay;
    # probing one would fail a fleet that is entirely healthy.
    It 'answers healthy without probing when no environment has a router' {

        # ACT
        $actualIsHealthy = Test-FleetRouterRelay `
            -VmReadiness @(New-VmReadiness -IsReady $true) `
            -HasRoutedEnvironment $false

        # ASSERT
        $actualIsHealthy |
            Should -BeTrue

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    # With nothing up, a failed probe cannot tell a stale relay from a router
    # still booting, and the readiness failure already fails the run.
    It 'answers healthy without probing when no VM is ready' {

        # ACT
        $actualIsHealthy = Test-FleetRouterRelay `
            -VmReadiness @(New-VmReadiness -IsReady $false) `
            -HasRoutedEnvironment $true

        # ASSERT
        $actualIsHealthy |
            Should -BeTrue

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    It 'returns the answer alone' {

        # ACT
        $actualOutput = @(Test-FleetRouterRelay `
            -VmReadiness @(New-VmReadiness -IsReady $true) `
            -HasRoutedEnvironment $true)

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -BeOfType [bool]
    }
}
