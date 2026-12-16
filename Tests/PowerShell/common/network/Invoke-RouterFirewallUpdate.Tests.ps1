BeforeAll {

    # Each collaborator has its own suite; stubbed here so no test reads a
    # vault, opens an SSH session or touches a router.
    function Read-VmProvisionerConfig { param([string] $SecretSuffix) }
    function Get-RouterManagementAddress { param([object] $Vm) }
    function New-RouterNftablesConf { param([string] $ManagementAddress) }
    function New-VmSshClientWithJump { param([object] $Vm, [TimeSpan] $Timeout) }
    function Update-RouterFirewallRuleset { param($SshClient, [string] $VmName, [string] $Ruleset) }
    function Assert-RouterReady { param($SshClient, [string] $VmName, [string] $PrivateIpAddress) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network\Invoke-RouterFirewallUpdate.ps1"

    function New-TestVms {
        @(
            [PSCustomObject]@{ vmName = 'router-a'; kind = 'router'; privateIpAddress = '10.10.0.1' }
            [PSCustomObject]@{ vmName = 'workload-1' }
            [PSCustomObject]@{ vmName = 'router-b'; kind = 'router'; privateIpAddress = '10.20.0.1' }
        )
    }

    # A session whose Dispose is counted, standing in for the SSH.NET one.
    function New-TestSession {
        $session = [PSCustomObject]@{ Client = [PSCustomObject]@{ Connected = $true } }

        $session | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
            $script:disposeCount++
        }

        $session
    }
}

Describe 'Invoke-RouterFirewallUpdate' {

    BeforeEach {
        $script:disposeCount = 0

        Mock Read-VmProvisionerConfig { New-TestVms }
        Mock Get-RouterManagementAddress { '192.168.137.1' }
        Mock New-RouterNftablesConf { 'the ruleset' }
        Mock New-VmSshClientWithJump { New-TestSession }
        Mock Update-RouterFirewallRuleset { }
        Mock Assert-RouterReady { }
    }

    It 'updates every router in the config and no workload' {

        # ARRANGE

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-E2E'

        # ASSERT
        Should -Invoke Update-RouterFirewallRuleset -Times 2 -Exactly

        Should -Invoke Update-RouterFirewallRuleset -Times 1 -Exactly -ParameterFilter {
            $VmName -eq 'router-a' -and $Ruleset -eq 'the ruleset'
        }

        Should -Invoke Update-RouterFirewallRuleset -Times 1 -Exactly -ParameterFilter {
            $VmName -eq 'router-b'
        }
    }

    It 'reads the config for the given secret suffix' {

        # ARRANGE

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-Production'

        # ASSERT
        Should -Invoke Read-VmProvisionerConfig -Times 1 -Exactly -ParameterFilter {
            $SecretSuffix -eq '-Production'
        }
    }

    It 'builds each router''s ruleset from its management address' {

        # ARRANGE

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' -VmName 'router-a'

        # ASSERT
        Should -Invoke Get-RouterManagementAddress -Times 1 -Exactly -ParameterFilter {
            $Vm.vmName -eq 'router-a'
        }

        Should -Invoke New-RouterNftablesConf -Times 1 -Exactly -ParameterFilter {
            $ManagementAddress -eq '192.168.137.1'
        }
    }

    # A router this reports as updated must be one the next provisioning run
    # accepts, so it ends with the check provisioning ends with.
    It 'runs the readiness check on each router after updating it' {

        # ARRANGE

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' -VmName 'router-b'

        # ASSERT
        Should -Invoke Assert-RouterReady -Times 1 -Exactly -ParameterFilter {
            $VmName -eq 'router-b' -and $PrivateIpAddress -eq '10.20.0.1'
        }
    }

    It 'updates only the named router when -VmName is given' {

        # ARRANGE

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' -VmName 'router-b'

        # ASSERT
        Should -Invoke Update-RouterFirewallRuleset -Times 1 -Exactly

        Should -Invoke Update-RouterFirewallRuleset -Times 1 -Exactly -ParameterFilter {
            $VmName -eq 'router-b'
        }
    }

    # A typo in the name must not read as "nothing needed updating".
    It 'throws when -VmName names no router in the config' {

        # ARRANGE
        $expectedMessage = "*does not hold a router VM named 'workload-1'*"

        # ACT
        $actualCall = { Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' -VmName 'workload-1' }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage
    }

    It 'throws when the config holds no router at all' {

        # ARRANGE
        $expectedMessage = "*does not hold any router VM*"

        Mock Read-VmProvisionerConfig { @([PSCustomObject]@{ vmName = 'workload-1' }) }

        # ACT
        $actualCall = { Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage
    }

    It 'closes the SSH session after a successful update' {

        # ARRANGE
        $expectedDisposeCount = 1

        # ACT
        Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' -VmName 'router-a'

        # ASSERT
        $script:disposeCount | Should -Be $expectedDisposeCount
    }

    # The first failure stops the run, and its session must still be closed.
    It 'closes the SSH session, and stops, when an update fails' {

        # ARRANGE
        $expectedMessage = '*nft rejected the new ruleset*'
        $expectedDisposeCount = 1

        Mock Update-RouterFirewallRuleset { throw 'nft rejected the new ruleset' }

        # ACT
        $actualCall = { Invoke-RouterFirewallUpdate -SecretSuffix '-E2E' }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage

        $script:disposeCount | Should -Be $expectedDisposeCount

        Should -Invoke Update-RouterFirewallRuleset -Times 1 -Exactly
        Should -Invoke Assert-RouterReady -Times 0 -Exactly
    }
}
