BeforeAll {

    # Invoke-VmCreation has a suite of its own;
    # Set-RouterSshRelay comes from Infrastructure.Network.Windows.
    function Set-RouterSshRelay { param($ConnectAddress) }

    function Invoke-VmCreation {
        param(
            $Vm,
            $SwitchName)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\vm\Invoke-FleetVmCreation.ps1"

    function New-Vm {
        param(
            $VmName,
            $Kind,
            $IpAddress)

        $vm = [ordered] @{
            vmName = $VmName
            kind = $Kind
            externalSwitchName = 'ExternalSwitch-Shared'
            privateSwitchName = 'env-prod'
        }

        if ($IpAddress) {
            $vm.ipAddress = $IpAddress
        }

        [PSCustomObject] $vm
    }
}

Describe 'Invoke-FleetVmCreation' {

    BeforeEach {

        $script:stepsInOrder = [System.Collections.Generic.List[string]]::new()

        Mock Invoke-VmCreation {
            $script:stepsInOrder.Add("create $($Vm.vmName)") }

        Mock Set-RouterSshRelay {
            $script:stepsInOrder.Add("relay $ConnectAddress") }
    }

    # A router's first NIC faces upstream; Invoke-VmCreation adds the private one.
    It 'puts a router''s first NIC on its external switch' {

        # ACT
        Invoke-FleetVmCreation `
            -NewVms @(New-Vm `
                -VmName 'router-prod' `
                -Kind 'router')

        # ASSERT
        Should -Invoke Invoke-VmCreation `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'router-prod' `
                    -and $SwitchName -eq 'ExternalSwitch-Shared'
            }
    }

    It 'puts a workload''s NIC on its environment''s private switch' {

        # ACT
        Invoke-FleetVmCreation `
            -NewVms @(New-Vm `
                -VmName 'wl-a' `
                -Kind 'workload')

        # ASSERT
        Should -Invoke Invoke-VmCreation `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-a' `
                    -and $SwitchName -eq 'env-prod'
            }
    }

    # A DHCP router's address is only known once Invoke-VmCreation found it.
    It 'lays the relay to a router once every VM is created' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'create router-prod'
            'create wl-a'
            'relay 192.168.137.11')

        $newVms = @(
            New-Vm `
                -VmName 'router-prod' `
                -Kind 'router' `
                -IpAddress '192.168.137.11'
            New-Vm `
                -VmName 'wl-a' `
                -Kind 'workload')

        # ACT
        Invoke-FleetVmCreation -NewVms $newVms

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'lays no relay for a router whose address is still unknown' {

        # ACT
        Invoke-FleetVmCreation `
            -NewVms @(New-Vm `
                -VmName 'router-prod' `
                -Kind 'router')

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    It 'lays no relay for a workload' {

        # ACT
        Invoke-FleetVmCreation -NewVms @(
            New-Vm `
                -VmName 'wl-a' `
                -Kind 'workload' `
                -IpAddress '10.10.0.10')

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    It 'creates nothing when no VM is new' {

        # ACT
        Invoke-FleetVmCreation -NewVms @()

        # ASSERT
        Should -Invoke Invoke-VmCreation `
            -Times 0
    }

    # A creation that fails stops the run: later VMs may depend on this one.
    It 'stops at the first VM that cannot be created' {

        # ARRANGE
        Mock Invoke-VmCreation { throw "wait for SSH timed out on '$($Vm.vmName)'" } `
            -ParameterFilter {
                $Vm.vmName -eq 'router-prod'
            }

        $newVms = @(
            New-Vm `
                -VmName 'router-prod' `
                -Kind 'router'
            New-Vm `
                -VmName 'wl-a' `
                -Kind 'workload')

        # ACT
        { Invoke-FleetVmCreation -NewVms $newVms } |
            Should -Throw "wait for SSH timed out on 'router-prod'"

        # ASSERT
        Should -Invoke Invoke-VmCreation `
            -Times 0 `
            -ParameterFilter {
                $Vm.vmName -eq 'wl-a'
            }
    }
}
