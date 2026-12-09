BeforeAll {

    # Pester needs the dependent command to exist before mocking; stub
    # at file scope so per-test Mocks attach.
    function Invoke-SshClientCommand { param(
        $SshClient,
        $Command) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\post\Assert-RouterReady.ps1"

    # Default SSH responses for a fully-ready router. Tests that exercise a
    # failure re-Mock Invoke-SshClientCommand to flip one command's output.
    function Set-HappyRouterMock {

        Mock Invoke-SshClientCommand {
            param($SshClient, $Command)

            switch -Regex ($Command) {

                'sysctl -n net\.ipv4\.ip_forward' {
                    [PSCustomObject] @{
                        Output = '1'
                        ExitStatus = 0
                        Error = '' }
                }

                'systemctl is-active' {
                    [PSCustomObject] @{
                        Output = 'active'
                        ExitStatus = 0
                        Error = '' }
                }

                'nft list ruleset' {
                    [PSCustomObject] @{
                        Output = @(
                            'table inet filter {',
                            '  chain input {',
                            '    type filter hook input priority filter; policy drop;',
                            '    iifname "ext0" ip saddr 192.168.137.1 tcp dport 22 accept',
                            '  }',
                            '  chain forward {',
                            '    iifname "priv0" oifname "ext0" accept',
                            '  }',
                            '}',
                            'table ip nat {',
                            '  chain postrouting {',
                            '    oifname "ext0" masquerade',
                            '  }',
                            '}'
                        )
                        ExitStatus = 0
                        Error = '' }
                }

                'ip -4 -o addr show dev priv0' {
                    [PSCustomObject] @{
                        Output = '2: priv0    inet 10.10.0.1/24 scope global priv0'
                        ExitStatus = 0
                        Error = '' }
                }

                default {
                    [PSCustomObject] @{
                        Output = ''
                        ExitStatus = 0
                        Error = '' }
                }
            }
        }
    }

    $script:Client = [PSCustomObject] @{ Connected = $true }

    function Invoke-AssertRouterReady {

        Assert-RouterReady `
            -SshClient $script:Client `
            -VmName 'router-e2e' `
            -PrivateIpAddress '10.10.0.1'
    }
}

Describe 'Assert-RouterReady' {

    Context 'fully-ready router' {

        It 'returns silently when forwarding, services, NAT rules and priv0 are all good' {

            # ARRANGE
            Set-HappyRouterMock

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Not -Throw
        }

        It 'queries systemctl is-active for every required service' {

            # ARRANGE
            $expectedProbeCount = 1
            $expectedNftablesProbe = 'systemctl is-active nftables.service'
            $expectedDnsmasqProbe = 'systemctl is-active dnsmasq.service'

            Set-HappyRouterMock

            # ACT
            Invoke-AssertRouterReady

            # ASSERT
            Should -Invoke Invoke-SshClientCommand `
                -Times $expectedProbeCount `
                -Exactly `
                -ParameterFilter {
                    $Command -eq $expectedNftablesProbe
                }

            Should -Invoke Invoke-SshClientCommand `
                -Times $expectedProbeCount `
                -Exactly `
                -ParameterFilter {
                    $Command -eq $expectedDnsmasqProbe
                }
        }
    }

    Context 'IPv4 forwarding' {

        It 'throws when net.ipv4.ip_forward is not 1' {

            # ARRANGE
            $expectedMessage = "*ip_forward*is '0'*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = '0'
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sysctl -n net.ipv4.ip_forward' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        It 'throws when the sysctl probe itself fails' {

            # ARRANGE
            $expectedMessage = "*sysctl on 'router-e2e' failed*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = ''
                    ExitStatus = 1
                    Error = 'permission denied' }
            } -ParameterFilter { $Command -eq 'sysctl -n net.ipv4.ip_forward' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }
    }

    Context 'required services active' {

        # The 2026-06 dnsmasq case: bind race left it 'inactive'.
        It 'throws naming the failing unit when is-active reports inactive' {

            # ARRANGE
            $expectedMessage = "*dnsmasq.service*router-e2e*inactive*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = 'inactive'
                    ExitStatus = 3
                    Error = '' }
            } -ParameterFilter { $Command -eq 'systemctl is-active dnsmasq.service' }

            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = "Active: inactive (dead)`nFailed to create listening socket for 10.10.0.1"
                    ExitStatus = 3
                    Error = '' }
            } -ParameterFilter { $Command -like 'systemctl status*dnsmasq.service*' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        It 'includes systemctl status output in the throw so the operator sees why' {

            # ARRANGE
            $expectedMessage = "*Cannot assign requested address*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = 'failed'
                    ExitStatus = 3
                    Error = '' }
            } -ParameterFilter { $Command -eq 'systemctl is-active dnsmasq.service' }

            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = 'Failed to create listening socket: Cannot assign requested address'
                    ExitStatus = 3
                    Error = '' }
            } -ParameterFilter { $Command -like 'systemctl status*dnsmasq.service*' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        # Renci.SshNet sometimes returns output with a trailing newline.
        It 'treats a trailing newline in is-active output the same as no newline' {

            # ARRANGE
            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = "active`n"
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -like 'systemctl is-active*' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Not -Throw
        }
    }

    Context 'NAT + FORWARD rules' {

        It 'throws when the MASQUERADE rule on ext0 is missing' {

            # ARRANGE
            $expectedMessage = "*MASQUERADE on ext0 not found*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                # FORWARD rule present, MASQUERADE absent.
                [PSCustomObject] @{
                    Output = 'iifname "priv0" oifname "ext0" accept'
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sudo nft list ruleset' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        It 'throws when the priv0 -> ext0 FORWARD rule is missing' {

            # ARRANGE
            $expectedMessage = "*FORWARD priv0 -> ext0 accept rule not found*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                # MASQUERADE present, FORWARD accept absent.
                [PSCustomObject] @{
                    Output = 'oifname "ext0" masquerade'
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sudo nft list ruleset' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }
    }

    Context 'INPUT chain' {

        # What a router built from the earlier seed reports: its INPUT
        # accepts everything, so its password sshd is open to any source.
        It 'throws when the INPUT chain accepts by default' {

            # ARRANGE
            $expectedMessage = "*INPUT chain on 'router-e2e' does not drop by default*Update-RouterFirewall.ps1*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = @(
                        'type filter hook input priority filter; policy accept;',
                        'iifname "priv0" oifname "ext0" accept',
                        'oifname "ext0" masquerade'
                    )
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sudo nft list ruleset' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        # A default-drop INPUT with no SSH rule would lock the provisioner
        # out on the next connect; better named here than met as a timeout.
        It 'throws when no rule admits SSH on ext0' {

            # ARRANGE
            $expectedMessage = "*INPUT rule admitting SSH on ext0 not found on 'router-e2e'*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = @(
                        'type filter hook input priority filter; policy drop;',
                        'iifname "priv0" oifname "ext0" accept',
                        'oifname "ext0" masquerade'
                    )
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sudo nft list ruleset' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }

        # The DHCP-mode seed cannot name a management host, so its SSH
        # rule carries no source address. That is still a listed rule.
        It 'accepts an SSH rule without a source address' {

            # ARRANGE
            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = @(
                        'type filter hook input priority filter; policy drop;',
                        'iifname "ext0" tcp dport 22 accept',
                        'iifname "priv0" oifname "ext0" accept',
                        'oifname "ext0" masquerade'
                    )
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'sudo nft list ruleset' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Not -Throw
        }
    }

    Context 'priv0 gateway IP' {

        It 'throws when priv0 does not carry the configured private IP' {

            # ARRANGE
            $expectedMessage = "*priv0 on 'router-e2e' does not carry 10.10.0.1*"

            Set-HappyRouterMock
            Mock Invoke-SshClientCommand {
                [PSCustomObject] @{
                    Output = '2: priv0    inet 10.99.0.1/24 scope global priv0'
                    ExitStatus = 0
                    Error = '' }
            } -ParameterFilter { $Command -eq 'ip -4 -o addr show dev priv0' }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw -ExpectedMessage $expectedMessage
        }
    }

    Context 'check ordering' {

        It 'checks forwarding before services - a forwarding failure short-circuits' {

            # ARRANGE
            $expectedSkippedProbe = 'systemctl is-active nftables.service'

            Set-HappyRouterMock
            $script:_probed = @()

            Mock Invoke-SshClientCommand {
                param($SshClient, $Command)

                $script:_probed += $Command

                if ($Command -eq 'sysctl -n net.ipv4.ip_forward') {

                    return [PSCustomObject] @{
                        Output = '0'
                        ExitStatus = 0
                        Error = '' }
                }

                [PSCustomObject] @{
                    Output = 'active'
                    ExitStatus = 0
                    Error = '' }
            }

            # ACT
            $actualCheck = { Invoke-AssertRouterReady }

            # ASSERT
            $actualCheck | Should -Throw

            $script:_probed | Should -Not -Contain $expectedSkippedProbe
        }
    }
}
