BeforeAll {

    # Deciding the upstream addressing mode has its own suite.
    function Test-RouterUsesExternalDhcp { param([object] $Vm) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\seed\Get-RouterManagementAddress.ps1"
}

Describe 'Get-RouterManagementAddress' {

    # On the Internal+ICS topology the host that manages the router is its gateway.
    It 'is the configured gateway for a statically addressed router' {

        # ARRANGE
        $expectedAddress = '192.168.137.1'

        Mock Test-RouterUsesExternalDhcp { $false }

        $router = [PSCustomObject]@{ vmName = 'router-prod'; gateway = '192.168.137.1' }

        # ACT
        $actualAddress = Get-RouterManagementAddress -Vm $router

        # ASSERT
        $actualAddress | Should -Be $expectedAddress
    }

    # A router that leases its upstream address has no configured gateway to name.
    It 'is empty for a router on external DHCP' {

        # ARRANGE
        Mock Test-RouterUsesExternalDhcp { $true }

        $router = [PSCustomObject]@{ vmName = 'router-prod' }

        # ACT
        $actualAddress = Get-RouterManagementAddress -Vm $router

        # ASSERT
        $actualAddress | Should -BeExactly ''
    }
}
