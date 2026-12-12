<#
.SYNOPSIS
    Integration tests for the fleet readiness check that ensure-vms-ready.ps1
    runs: Invoke-FleetReadinessCheck with the real readiness walk, readiness
    chain, relay check and reports beneath it.

.DESCRIPTION
    Only what reaches outside the process is mocked: the config read, the
    power-on, the environment grouping, the router address lookup, the SSH
    probe and the relay probe. Each function's own decisions are covered by
    its unit suite; these cases check that the pieces agree on what they hand
    one another.
#>

BeforeAll {

    function Read-VmProvisionerConfig { param($SecretSuffix) }
    function Invoke-VmFleetPowerOn { param($VmDefs) }
    function Group-VmsByEnvironment { param($VmDefs) }
    function Resolve-ExistingRouterIp { param($RouterVm) }
    function Test-RouterSshRelay { }

    $common = "$PSScriptRoot\..\..\..\hyper-v\ubuntu\PowerShell\common"

    . "$common\network\Get-HostNetworkRepairCommand.ps1"
    . "$common\network\Test-FleetRouterRelay.ps1"
    . "$common\power\Write-FleetPowerOnReport.ps1"
    . "$common\ssh\Invoke-FleetReadinessCheck.ps1"
    . "$common\ssh\Resolve-FleetReadiness.ps1"
    . "$common\ssh\Resolve-VmReadinessStatus.ps1"
    . "$common\ssh\Write-FleetReadinessReport.ps1"

    function New-Vm {
        param($VmName)

        [PSCustomObject] @{
            vmName = $VmName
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

Describe 'Invoke-FleetReadinessCheck - integration' {

    BeforeEach {

        Mock Write-Host { }
        Mock Resolve-ExistingRouterIp { }

        Mock Read-VmProvisionerConfig {
            , @(
                New-Vm -VmName 'router-prod'
                New-Vm -VmName 'wl-a'
                New-Vm -VmName 'wl-b')
        }

        Mock Invoke-VmFleetPowerOn {
            [PSCustomObject] @{
                Transitions = @()
                Failed = @()
            }
        }

        Mock Group-VmsByEnvironment {
            [PSCustomObject] @{
                Name = 'prod'
                RouterVms = @(New-Vm -VmName 'router-prod')
                WorkloadVms = @(
                    New-Vm -VmName 'wl-a'
                    New-Vm -VmName 'wl-b')
            }
        }

        Mock Wait-VmSshAccessible {
            [PSCustomObject] @{
                Reachable = $true }
        }

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $true `
                -Reason 'SSH relay healthy' }
    }

    It 'reports every VM ready and returns 0 for a healthy fleet' {

        # ARRANGE
        $expectedSummary = 'Ready: 3, Unreachable: 0, Power-on failed: 0'

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 0

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedSummary
            }

        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly
    }

    It 'probes each workload through the router it reached first' {

        # ACT
        Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        Should -Invoke Wait-VmSshAccessible `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'router-prod' `
                    -and $null -eq $RouterVm
            }

        Should -Invoke Wait-VmSshAccessible `
            -Times 2 `
            -Exactly `
            -ParameterFilter {
                $RouterVm.vmName -eq 'router-prod'
            }
    }

    It 'holds back the workloads of an unreachable router, skips the relay probe and returns 1' {

        # ARRANGE
        $expectedSummary = 'Ready: 0, Unreachable: 3, Power-on failed: 0'

        Mock Wait-VmSshAccessible {
            [PSCustomObject] @{
                Reachable = $false }
        }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 1

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq 'wl-a: Unreachable (router not ready)'
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedSummary
            }

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    # The probe's own error is what tells a booting VM from a stopped one.
    It 'prints the reason when the probe throws, and counts the VM unreachable' {

        # ARRANGE
        Mock Wait-VmSshAccessible { throw "VM 'wl-b' is no longer Running (state: Off)." } `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-b'
            }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 1

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq "    reason: VM 'wl-b' is no longer Running (state: Off)."
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq 'wl-b: Unreachable'
            }
    }

    It 'leaves a VM that failed to power on out of the wait and counts it apart' {

        # ARRANGE
        $expectedSummary = 'Ready: 2, Unreachable: 0, Power-on failed: 1'

        Mock Invoke-VmFleetPowerOn {
            [PSCustomObject] @{
                Transitions = @()
                Failed = @([PSCustomObject] @{
                        VmName = 'wl-a'
                        Reason = 'boom' })
            }
        }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 1

        Should -Invoke Wait-VmSshAccessible `
            -Times 0 `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-a'
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedSummary
            }
    }

    It 'returns 1 with the repair when every VM is ready but the relay is broken' {

        # ARRANGE
        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $false `
                -Reason 'no SSH banner arrived' }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 1

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -like '  Repair: *Test-HostNetworkPreflight.ps1 -AutoRepair'
            }
    }

    It 'probes no relay, and returns 0, for a fleet with no router' {

        # ARRANGE
        Mock Group-VmsByEnvironment {
            [PSCustomObject] @{
                Name = 'standalone'
                RouterVms = @()
                WorkloadVms = @(New-Vm -VmName 'standalone-a')
            }
        }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Test'

        # ASSERT
        $actualExitCode |
            Should -Be 0

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }
}
