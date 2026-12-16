BeforeAll {

    # Infrastructure.Network.Windows is not loaded here; these stand in for
    # the two commands the check calls.
    function Get-NetshPortProxyRules { }

    function Test-RouterSshRelay {
        param(
            $ListenAddress,
            $ListenPort,
            $TimeoutSeconds)
    }

    function Get-NetworkModuleMinimumVersion { }

    $powerShellSlice = "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell"

    # The relay's port is a constant with no decision in it, so the real
    # reader supplies the default.
    . "$powerShellSlice\common\network\Get-RouterSshRelayListenPort.ps1"

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging\Assert-RouterRelayForStaging.ps1"

    function New-PortProxyRule {
        param($ListenPort)

        [PSCustomObject] @{
            ListenAddress = '0.0.0.0'
            ListenPort = $ListenPort
            ConnectAddress = '192.168.137.11'
            ConnectPort = 22
        }
    }

    function New-RelayResult {
        param(
            [bool] $IsOk,
            $Reason)

        [PSCustomObject] @{
            Ok = $IsOk
            Stage = 'Banner'
            Banner = 'SSH-2.0-OpenSSH_9.6p1'
            Reason = $Reason
        }
    }
}

Describe 'Assert-RouterRelayForStaging' {

    BeforeEach {

        Mock Import-Module { }
        Mock Get-NetworkModuleMinimumVersion { '9.9.9' }
        Mock Get-NetshPortProxyRules { New-PortProxyRule -ListenPort 2222 }

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $true `
                -Reason 'healthy' }
    }

    # Below the required version the probe passes a relay WSL cannot reach.
    It 'loads the network module at the version the provisioner requires' {

        # ACT
        Assert-RouterRelayForStaging

        # ASSERT
        Should -Invoke Import-Module `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Name -eq 'Infrastructure.Network.Windows' `
                    -and $MinimumVersion -eq '9.9.9'
            }
    }

    It 'returns quietly when the configured relay answers' {

        # ACT / ASSERT
        { Assert-RouterRelayForStaging } |
            Should -Not -Throw

        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ListenPort -eq 2222
            }
    }

    # Every host would fail as UNREACHABLE after the staging run had already
    # spent its downloads.
    It 'refuses to stage, with the probe''s reason, when the relay is broken' {

        # ARRANGE
        $expectedMessage =
            'Stage-ToolchainArtifacts: the controller -> router SSH relay is ' +
            'not usable, so every host would fail as UNREACHABLE after ' +
            'staging. Refusing to stage. no SSH banner arrived'

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -IsOk $false `
                -Reason 'no SSH banner arrived' }

        # ACT
        $actualError = { Assert-RouterRelayForStaging } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message | Should -Be $expectedMessage
    }

    # An estate with no router lays no relay, so there is nothing to probe.
    It 'skips the probe when no portproxy is laid' {

        # ARRANGE
        Mock Get-NetshPortProxyRules { }

        # ACT / ASSERT
        { Assert-RouterRelayForStaging } |
            Should -Not -Throw

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    It 'skips the probe when the only portproxy is on another port' {

        # ARRANGE
        Mock Get-NetshPortProxyRules { New-PortProxyRule -ListenPort 8222 }

        # ACT
        Assert-RouterRelayForStaging

        # ASSERT
        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    It 'looks for the relay on the port the caller names' {

        # ARRANGE
        Mock Get-NetshPortProxyRules { New-PortProxyRule -ListenPort 8222 }

        # ACT
        Assert-RouterRelayForStaging -ListenPort 8222

        # ASSERT
        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ListenPort -eq 8222
            }
    }

    # A module that will not load says nothing about the relay.
    # Thrown, it would let a dependency gap take toolchain provisioning down.
    It 'neither throws nor probes when the network module cannot be loaded' {

        # ARRANGE
        Mock Import-Module { throw 'module not found' }

        # ACT / ASSERT
        { Assert-RouterRelayForStaging } |
            Should -Not -Throw

        Should -Invoke Get-NetshPortProxyRules `
            -Times 0

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }
}
