BeforeAll {

    # Each collaborator has a suite of its own; stubbed here so only the
    # router-first walk is under test.
    function Group-VmsByEnvironment { param($VmDefs) }
    function Resolve-ExistingRouterIp { param($RouterVm) }

    function Resolve-VmReadinessStatus {
        param(
            $Vm,
            $RouterVm,
            $Kind,
            $TimeoutMinutes)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\ssh\Resolve-FleetReadiness.ps1"

    function New-Vm {
        param($VmName)

        [PSCustomObject] @{
            vmName = $VmName
        }
    }

    function New-Environment {
        param(
            $RouterVms = @(),
            $WorkloadVms = @())

        [PSCustomObject] @{
            Name = 'prod'
            RouterVms = $RouterVms
            WorkloadVms = $WorkloadVms
        }
    }

    function Invoke-ResolveFleetReadiness {
        param($FailedPowerOnNames = @())

        Resolve-FleetReadiness `
            -VmDefs @() `
            -FailedPowerOnNames $FailedPowerOnNames `
            -TimeoutMinutes 5
    }

    function Get-StatusByVm {
        param($FleetReadiness)

        $statusByVm = @{}

        foreach ($entry in $FleetReadiness.VmReadiness) {
            $statusByVm[$entry.VmName] = $entry.Status
        }

        $statusByVm
    }
}

Describe 'Resolve-FleetReadiness' {

    BeforeEach {

        $script:waitOrder = [System.Collections.Generic.List[string]]::new()

        Mock Resolve-ExistingRouterIp { }

        Mock Resolve-VmReadinessStatus {

            $script:waitOrder.Add($Vm.vmName)

            'Ready'
        }

        Mock Group-VmsByEnvironment {
            New-Environment `
                -RouterVms @(New-Vm -VmName 'router-prod') `
                -WorkloadVms @(
                    New-Vm -VmName 'wl-a'
                    New-Vm -VmName 'wl-b')
        }
    }

    # A workload is reached only through a live router.
    It 'waits for the router before its workloads' {

        # ARRANGE
        $expectedWaitOrder = @(
            'router-prod'
            'wl-a'
            'wl-b')

        # ACT
        Invoke-ResolveFleetReadiness

        # ASSERT
        $script:waitOrder | Should -Be $expectedWaitOrder
    }

    It 'probes the router directly and each workload through the router' {

        # ACT
        Invoke-ResolveFleetReadiness

        # ASSERT
        Should -Invoke Resolve-VmReadinessStatus `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'router-prod' `
                    -and $null -eq $RouterVm `
                    -and $Kind -eq 'router' `
                    -and $TimeoutMinutes -eq 5
            }

        Should -Invoke Resolve-VmReadinessStatus `
            -Times 2 `
            -Exactly `
            -ParameterFilter {
                $RouterVm.vmName -eq 'router-prod' `
                    -and $Kind -eq 'workload'
            }
    }

    It 'returns each VM with its status and flags, in the order they were waited for' {

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        $actualFleet.VmReadiness.VmName |
            Should -Be @('router-prod', 'wl-a', 'wl-b')

        $actualFleet.VmReadiness.IsReady |
            Should -Be @($true, $true, $true)

        $actualFleet.VmReadiness.HasPowerOnFailed |
            Should -Be @($false, $false, $false)

        $actualFleet.HasRoutedEnvironment |
            Should -BeTrue
    }

    # Every VM this sees is already provisioned, so the router's address is
    # looked up the way an existing router's is.
    It 'marks the router as existing before resolving its address' {

        # ACT
        Invoke-ResolveFleetReadiness

        # ASSERT
        Should -Invoke Resolve-ExistingRouterIp `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $RouterVm.vmName -eq 'router-prod' `
                    -and $RouterVm._state -eq 'existing'
            }
    }

    It 'keeps a state the router already carries' {

        # ARRANGE
        Mock Group-VmsByEnvironment {

            $router = New-Vm -VmName 'router-prod'

            Add-Member `
                -InputObject $router `
                -MemberType NoteProperty `
                -Name '_state' `
                -Value 'new'

            New-Environment -RouterVms @($router)
        }

        # ACT
        Invoke-ResolveFleetReadiness

        # ASSERT
        Should -Invoke Resolve-ExistingRouterIp `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $RouterVm._state -eq 'new'
            }
    }

    It 'holds back every workload, without a wait, when the router is unreachable' {

        # ARRANGE
        Mock Resolve-VmReadinessStatus {
            $Vm.vmName -eq 'router-prod' `
                ? 'Unreachable' `
                : 'Ready' }

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        $actualStatusByVm = Get-StatusByVm -FleetReadiness $actualFleet

        $actualStatusByVm['wl-a'] |
            Should -Be 'Unreachable (router not ready)'

        $actualStatusByVm['wl-b'] |
            Should -Be 'Unreachable (router not ready)'

        Should -Invoke Resolve-VmReadinessStatus `
            -Times 0 `
            -ParameterFilter {
                $Kind -eq 'workload'
            }
    }

    # A VM Hyper-V could not start cannot answer, so it is not waited for.
    It 'marks a router that failed to power on, and holds back its workloads, without a wait' {

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness -FailedPowerOnNames @('router-prod')

        # ASSERT
        $actualStatusByVm = Get-StatusByVm -FleetReadiness $actualFleet

        $actualStatusByVm['router-prod'] |
            Should -Be 'Power-on failed'

        $actualStatusByVm['wl-a'] |
            Should -Be 'Unreachable (router not ready)'

        $actualFleet.VmReadiness[0].HasPowerOnFailed |
            Should -BeTrue

        Should -Invoke Resolve-VmReadinessStatus `
            -Times 0

        Should -Invoke Resolve-ExistingRouterIp `
            -Times 0
    }

    It 'marks a workload that failed to power on and still waits for its sibling' {

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness -FailedPowerOnNames @('wl-a')

        # ASSERT
        $actualStatusByVm = Get-StatusByVm -FleetReadiness $actualFleet

        $actualStatusByVm['wl-a'] |
            Should -Be 'Power-on failed'

        $actualStatusByVm['wl-b'] |
            Should -Be 'Ready'

        Should -Invoke Resolve-VmReadinessStatus `
            -Times 0 `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-a'
            }
    }

    It 'keeps a workload''s own failure to itself' {

        # ARRANGE
        Mock Resolve-VmReadinessStatus {
            $Vm.vmName -eq 'wl-b' `
                ? 'Unreachable' `
                : 'Ready' }

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        $actualFleet.VmReadiness.IsReady | Should -Be @($true, $true, $false)
    }

    It 'probes the workloads of an environment with no router directly' {

        # ARRANGE
        Mock Group-VmsByEnvironment {
            New-Environment -WorkloadVms @(
                New-Vm -VmName 'standalone-a'
                New-Vm -VmName 'standalone-b')
        }

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        $actualFleet.HasRoutedEnvironment |
            Should -BeFalse

        Should -Invoke Resolve-VmReadinessStatus `
            -Times 2 `
            -Exactly `
            -ParameterFilter {
                $null -eq $RouterVm `
                    -and $Kind -eq 'workload'
            }
    }

    # Environments do not share routers, so one dead router blocks only its own.
    It 'holds back only the workloads of the environment whose router is down' {

        # ARRANGE
        Mock Group-VmsByEnvironment {

            New-Environment `
                -RouterVms @(New-Vm -VmName 'router-a') `
                -WorkloadVms @(New-Vm -VmName 'wl-a')

            New-Environment `
                -RouterVms @(New-Vm -VmName 'router-b') `
                -WorkloadVms @(New-Vm -VmName 'wl-b')
        }

        Mock Resolve-VmReadinessStatus {
            $Vm.vmName -eq 'router-a' `
                ? 'Unreachable' `
                : 'Ready' }

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        $actualStatusByVm = Get-StatusByVm -FleetReadiness $actualFleet

        $actualStatusByVm['wl-a'] |
            Should -Be 'Unreachable (router not ready)'

        $actualStatusByVm['wl-b'] |
            Should -Be 'Ready'
    }

    It 'returns no entries and no routed environment for an empty fleet' {

        # ARRANGE
        Mock Group-VmsByEnvironment { }

        # ACT
        $actualFleet = Invoke-ResolveFleetReadiness

        # ASSERT
        @($actualFleet.VmReadiness).Count | Should -Be 0
        $actualFleet.HasRoutedEnvironment | Should -BeFalse
    }
}
