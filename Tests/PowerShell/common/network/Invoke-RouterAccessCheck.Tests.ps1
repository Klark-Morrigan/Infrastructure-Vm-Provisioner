BeforeAll {

    # The module's own suite covers the probe and the portproxy parser, and
    # the install and the notice have suites of their own; stubbed here so
    # each test decides them and no test installs a module or opens a socket.
    function Install-NetworkModuleOrWarn { param([string] $CheckSubject) }
    function Get-NetshPortProxyRules { param($ErrorAction) }

    function Test-RouterSshRelay {
        param(
            $ListenPort,
            $TimeoutSeconds)
    }

    function Write-CheckCouldNotRunNotice {
        param(
            $CheckName,
            $ErrorRecord)
    }

    $net = "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network"

    # Constants with no decision in them, so the real readers run.
    . "$net\Get-HostNetworkRepairCommand.ps1"
    . "$net\Get-RouterSshRelayListenPort.ps1"

    . "$net\Invoke-RouterAccessCheck.ps1"

    function New-RelayRule {

        [PSCustomObject] @{
            ListenAddress = '0.0.0.0'
            ListenPort = 2222
            ConnectAddress = '192.168.137.11'
            ConnectPort = 22
        }
    }

    # What Test-RouterSshRelay returns: a verdict, the stage it stopped at
    # and the sentence for the operator.
    function New-RelayResult {
        param(
            [bool] $IsOk = $false,
            $Stage,
            $Reason)

        [PSCustomObject] @{
            Ok = $IsOk
            Stage = $Stage
            Reason = $Reason
        }
    }

    function New-HealthyRelayResult {

        New-RelayResult `
            -IsOk $true `
            -Stage 'Firewall' `
            -Reason 'SSH relay healthy.'
    }
}

Describe 'Invoke-RouterAccessCheck' {

    BeforeEach {

        Mock Write-Host { }
        Mock Write-CheckCouldNotRunNotice { }
        Mock Install-NetworkModuleOrWarn { $true }
        Mock Get-NetshPortProxyRules { New-RelayRule }
    }

    It 'returns 0 when the probe reports a healthy relay' {

        # ARRANGE
        $expectedExitCode = 0

        Mock Test-RouterSshRelay { New-HealthyRelayResult }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    It 'returns 1 when the probe reports a fault' {

        # ARRANGE
        $expectedExitCode = 1

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -Stage 'Banner' `
                -Reason 'No SSH banner arrived.' }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    # A missing module is no verdict on the relay. Reported as a broken relay,
    # it would send an operator to repair host networking that was never at fault.
    It 'returns 2, and does not probe, when the network module cannot be installed' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Install-NetworkModuleOrWarn { $false }
        Mock Test-RouterSshRelay { }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Test-RouterSshRelay `
            -Times 0
    }

    It 'installs the network module as a check of the router SSH relay' {

        # ARRANGE
        Mock Test-RouterSshRelay { New-HealthyRelayResult }

        # ACT
        Invoke-RouterAccessCheck |
            Out-Null

        # ASSERT
        Should -Invoke Install-NetworkModuleOrWarn `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $CheckSubject -eq 'the router SSH relay'
            }
    }

    # A probe that throws reached no verdict.
    # Left to escape, it would end the script with exit 1: a broken relay.
    It 'returns 2, with the notice, when the probe breaks before a verdict' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Test-RouterSshRelay { throw 'socket layer unavailable' }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Write-CheckCouldNotRunNotice `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $CheckName -eq 'The router SSH relay check' `
                    -and $ErrorRecord.Exception.Message -eq 'socket layer unavailable'
            }
    }

    It 'probes the operator-supplied port with the operator-supplied budget' {

        # ARRANGE
        Mock Test-RouterSshRelay { New-HealthyRelayResult }

        # ACT
        Invoke-RouterAccessCheck `
            -ListenPort 8222 `
            -TimeoutSeconds 10 |
            Out-Null

        # ASSERT
        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ListenPort -eq 8222 `
                    -and $TimeoutSeconds -eq 10
            }
    }

    It 'probes the port the relay is laid on when the operator names none' {

        # ARRANGE
        $expectedListenPort = 2222

        Mock Test-RouterSshRelay { New-HealthyRelayResult }

        # ACT
        Invoke-RouterAccessCheck |
            Out-Null

        # ASSERT
        Should -Invoke Test-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ListenPort -eq $expectedListenPort
            }
    }

    It 'ends a fault report with the command that repairs it' {

        # ARRANGE
        $expectedLine = 'Repair: .\hyper-v\ubuntu\PowerShell\Test-HostNetworkPreflight.ps1 -AutoRepair'

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -Stage 'Banner' `
                -Reason 'No SSH banner arrived.' }

        # ACT
        Invoke-RouterAccessCheck |
            Out-Null

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    # An estate with no relay laid still gets a verdict from the probe;
    # the missing portproxy is only reported beside it.
    It 'still probes when no portproxy is configured on the port' {

        # ARRANGE
        $expectedExitCode = 1

        Mock Get-NetshPortProxyRules { }

        Mock Test-RouterSshRelay {
            New-RelayResult `
                -Stage 'Connect' `
                -Reason 'No SSH relay listening.' }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    # The caller does `exit (Invoke-RouterAccessCheck ...)`:
    # anything else on the output stream would break that.
    It 'returns the exit code alone' {

        # ARRANGE
        Mock Test-RouterSshRelay { New-HealthyRelayResult }

        # ACT
        $actualOutput = @(Invoke-RouterAccessCheck)

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -BeOfType [int]
    }
}
