BeforeAll {

    # Every collaborator has a suite of its own, or comes from
    # Infrastructure.Network.Windows; stubbed here so only the order and the
    # wiring are under test.
    function Group-VmsByEnvironment { param($VmDefs) }
    function Initialize-PrivateSwitch { param($Name) }
    function Resolve-ExistingRouterIp { param($RouterVm) }

    function Invoke-NetworkSetup {
        param(
            $RouterVm,
            $WorkloadVms)
    }

    function Initialize-ExternalSwitch {
        param(
            $Name,
            $NetAdapterName)
    }

    function Assert-HostNetworkPreflight {
        param(
            $SwitchName,
            $WanAdapterName,
            $DnsProbeTarget,
            [switch] $AllowInternetRouteFault)
    }

    function Set-RouterSshRelay {
        param(
            $ConnectAddress,
            [switch] $FirewallOnly)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\network\Invoke-HostNetworkSetup.ps1"

    function New-RouterVm {
        param(
            $IpAddress,
            $Gateway)

        $router = [ordered] @{
            vmName = 'router-prod'
            externalSwitchName = 'ExternalSwitch-Shared'
            externalAdapterName = 'WiFi'
            privateSwitchName = 'env-prod'
        }

        if ($IpAddress) {
            $router.ipAddress = $IpAddress
        }

        if ($Gateway) {
            $router.gateway = $Gateway
        }

        [PSCustomObject] $router
    }

    function New-Environment {
        param(
            $RouterVms = @(),
            $WorkloadVms = @())

        [PSCustomObject] @{
            Name = 'env-prod'
            RouterVms = $RouterVms
            WorkloadVms = $WorkloadVms
        }
    }
}

Describe 'Invoke-HostNetworkSetup' {

    BeforeEach {

        $script:stepsInOrder = [System.Collections.Generic.List[string]]::new()

        $script:workloads = @(
            [PSCustomObject] @{
                vmName = 'wl-a' }
            [PSCustomObject] @{
                vmName = 'wl-b' })

        Mock Group-VmsByEnvironment {
            New-Environment `
                -RouterVms @(New-RouterVm -IpAddress '192.168.137.11') `
                -WorkloadVms $script:workloads
        }

        Mock Invoke-NetworkSetup { $script:stepsInOrder.Add('legacy NAT cleanup') }
        Mock Initialize-ExternalSwitch { $script:stepsInOrder.Add('external switch') }
        Mock Initialize-PrivateSwitch { $script:stepsInOrder.Add('private switch') }
        Mock Assert-HostNetworkPreflight { $script:stepsInOrder.Add('preflight') }
        Mock Resolve-ExistingRouterIp { $script:stepsInOrder.Add('router address') }
        Mock Set-RouterSshRelay { $script:stepsInOrder.Add('relay') }
    }

    # Stale NAT state would fail the preflight's collision check,
    # and the preflight's first check is that the switch exists.
    It 'clears legacy NAT, ensures both switches, runs the preflight, then lays the relay' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'legacy NAT cleanup'
            'external switch'
            'private switch'
            'preflight'
            'router address'
            'relay')

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'checks the router''s external switch against its WAN adapter' {

        # ACT
        Invoke-HostNetworkSetup `
            -VmDefs @() `
            -AllowInternetRouteFault

        # ASSERT
        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $SwitchName -eq 'ExternalSwitch-Shared' `
                    -and $WanAdapterName -eq 'WiFi' `
                    -and $AllowInternetRouteFault.IsPresent
            }
    }

    It 'probes DNS at a static router''s gateway' {

        # ARRANGE
        Mock Group-VmsByEnvironment {
            New-Environment -RouterVms @(
                New-RouterVm `
                    -IpAddress '192.168.137.11' `
                    -Gateway '192.168.137.1')
        }

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $DnsProbeTarget -eq '192.168.137.1'
            }
    }

    # A DHCP router has no gateway field; the preflight skips its DNS check.
    It 'passes no DNS probe target for a router with no gateway' {

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                -not $DnsProbeTarget
            }
    }

    It 'lays the relay to a router whose address is known' {

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ConnectAddress -eq '192.168.137.11' `
                    -and -not $FirewallOnly
            }
    }

    # The portproxy needs an address to forward to;
    # VM creation lays it once the router has one.
    It 'lays only the relay''s firewall rule for a router with no address yet' {

        # ARRANGE
        Mock Group-VmsByEnvironment {
            New-Environment -RouterVms @(New-RouterVm)
        }

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $FirewallOnly.IsPresent
            }
    }

    # Without it, a workload's SSH wait tries its private address directly,
    # which the host has no route to, and times out with no diagnosis.
    It 'stamps every workload with its environment''s router' {

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        $script:workloads[0]._RouterVm.vmName | Should -Be 'router-prod'
        $script:workloads[1]._RouterVm.vmName | Should -Be 'router-prod'
    }

    It 'replaces a router a workload already carried' {

        # ARRANGE
        Add-Member `
            -InputObject $script:workloads[0] `
            -MemberType NoteProperty `
            -Name '_RouterVm' `
            -Value 'a stale router'

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        $script:workloads[0]._RouterVm.vmName | Should -Be 'router-prod'
    }

    It 'leaves an environment with no router alone' {

        # ARRANGE
        Mock Group-VmsByEnvironment {
            New-Environment -WorkloadVms $script:workloads
        }

        # ACT
        Invoke-HostNetworkSetup -VmDefs @()

        # ASSERT
        $script:stepsInOrder.Count | Should -Be 0
        $script:workloads[0].PSObject.Properties['_RouterVm'] | Should -BeNullOrEmpty
    }

    # A preflight that fails must stop the run before the relay is laid
    # to a host it has just found broken.
    It 'lays no relay when the preflight fails' {

        # ARRANGE
        Mock Assert-HostNetworkPreflight { throw 'Host network preflight failed (1 FAIL)' }

        # ACT
        { Invoke-HostNetworkSetup -VmDefs @() } |
            Should -Throw 'Host network preflight failed (1 FAIL)'

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }
}
