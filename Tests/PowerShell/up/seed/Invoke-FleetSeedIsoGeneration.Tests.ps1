BeforeAll {

    # Both seed writers have suites of their own.
    function Invoke-SeedIsoGeneration { param($Vm) }
    function Invoke-RouterSeedIsoGeneration { param($Vm) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\seed\Invoke-FleetSeedIsoGeneration.ps1"

    function New-Vm {
        param(
            $VmName,
            $Kind)

        [PSCustomObject] @{
            vmName = $VmName
            kind = $Kind
        }
    }
}

Describe 'Invoke-FleetSeedIsoGeneration' {

    BeforeEach {

        Mock Invoke-SeedIsoGeneration { }
        Mock Invoke-RouterSeedIsoGeneration { }
    }

    It 'writes the router seed for a router' {

        # ACT
        Invoke-FleetSeedIsoGeneration `
            -NewVms @(New-Vm `
                -VmName 'router-prod' `
                -Kind 'router')

        # ASSERT
        Should -Invoke Invoke-RouterSeedIsoGeneration `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'router-prod'
            }

        Should -Invoke Invoke-SeedIsoGeneration `
            -Times 0
    }

    It 'writes the workload seed for a workload' {

        # ACT
        Invoke-FleetSeedIsoGeneration `
            -NewVms @(New-Vm `
                -VmName 'wl-a' `
                -Kind 'workload')

        # ASSERT
        Should -Invoke Invoke-SeedIsoGeneration `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-a'
            }

        Should -Invoke Invoke-RouterSeedIsoGeneration `
            -Times 0
    }

    It 'writes one seed per VM' {

        # ARRANGE
        $newVms = @(
            New-Vm -VmName 'router-prod' -Kind 'router'
            New-Vm -VmName 'wl-a' -Kind 'workload'
            New-Vm -VmName 'wl-b' -Kind 'workload')

        # ACT
        Invoke-FleetSeedIsoGeneration -NewVms $newVms

        # ASSERT
        Should -Invoke Invoke-RouterSeedIsoGeneration `
            -Times 1 `
            -Exactly

        Should -Invoke Invoke-SeedIsoGeneration `
            -Times 2 `
            -Exactly
    }

    It 'writes nothing when no VM is new' {

        # ACT
        Invoke-FleetSeedIsoGeneration -NewVms @()

        # ASSERT
        Should -Invoke Invoke-SeedIsoGeneration `
            -Times 0

        Should -Invoke Invoke-RouterSeedIsoGeneration `
            -Times 0
    }
}
