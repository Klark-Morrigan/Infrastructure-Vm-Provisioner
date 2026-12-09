# PSAvoidOverwritingBuiltInCmdlets is suppressed file-wide: the BeforeAll
# stub deliberately shadows Import-Module so Pester has a symbol to mock and
# no test imports a real module. This is the test-double seam, not accidental
# shadowing.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidOverwritingBuiltInCmdlets', '',
    Justification = 'Test stub deliberately shadows a built-in as a Pester mock seam')]
param()

BeforeAll {

    # The module's own suite covers the probe and the portproxy parser, and the
    # floor has its own suite; stubbed here so each test decides them and no
    # test imports a real module or opens a socket.
    function Import-Module { param($Name, $MinimumVersion, $ErrorAction) }
    function Get-NetworkModuleMinimumVersion { }
    function Get-NetshPortProxyRules { param($ErrorAction) }
    function Test-RouterSshRelay { param($ListenPort, $TimeoutSeconds) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network\Invoke-RouterAccessCheck.ps1"

    function New-RelayRule {
        [PSCustomObject]@{
            ListenAddress = '0.0.0.0'; ListenPort = 2222
            ConnectAddress = '192.168.137.11'; ConnectPort = 22
        }
    }
}

Describe 'Invoke-RouterAccessCheck' {

    BeforeEach {
        Mock Import-Module { }
        Mock Get-NetworkModuleMinimumVersion { '9.9.9' }
        Mock Get-NetshPortProxyRules { New-RelayRule }
    }

    It 'returns 0 when the probe reports a healthy relay' {

        # ARRANGE
        $expectedExitCode = 0

        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $true; Stage = 'Firewall'; Reason = 'SSH relay healthy.' }
        }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    It 'returns 1 when the probe reports a fault' {

        # ARRANGE
        $expectedExitCode = 1

        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $false; Stage = 'Banner'; Reason = 'No SSH banner arrived.' }
        }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    # A missing module is no verdict on the relay. Reported as a broken relay,
    # it would send an operator to repair host networking that was never at fault.
    It 'returns 2, and does not probe, when the module floor is not installed' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Import-Module { throw 'module not found' }
        Mock Test-RouterSshRelay { }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Test-RouterSshRelay -Times 0 -Exactly
    }

    It 'imports the network module at the provisioner''s floor' {

        # ARRANGE
        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $true; Stage = 'Firewall'; Reason = 'SSH relay healthy.' }
        }

        # ACT
        Invoke-RouterAccessCheck | Out-Null

        # ASSERT
        Should -Invoke Import-Module -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Infrastructure.Network.Windows' -and $MinimumVersion -eq '9.9.9'
        }
    }

    It 'probes the operator-supplied port with the operator-supplied budget' {

        # ARRANGE
        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $true; Stage = 'Firewall'; Reason = 'SSH relay healthy.' }
        }

        # ACT
        Invoke-RouterAccessCheck -ListenPort 8222 -TimeoutSeconds 10 | Out-Null

        # ASSERT
        Should -Invoke Test-RouterSshRelay -Times 1 -Exactly -ParameterFilter {
            $ListenPort -eq 8222 -and $TimeoutSeconds -eq 10
        }
    }

    # An estate with no relay laid still gets a verdict from the probe;
    # the missing portproxy is only reported beside it.
    It 'still probes when no portproxy is configured on the port' {

        # ARRANGE
        $expectedExitCode = 1

        Mock Get-NetshPortProxyRules { }

        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $false; Stage = 'Connect'; Reason = 'No SSH relay listening.' }
        }

        # ACT
        $actualExitCode = Invoke-RouterAccessCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode
    }

    # The caller does `exit (Invoke-RouterAccessCheck ...)`:
    # anything else on the output stream would break that.
    It 'returns the exit code alone' {

        # ARRANGE
        Mock Test-RouterSshRelay {
            [PSCustomObject]@{ Ok = $true; Stage = 'Firewall'; Reason = 'SSH relay healthy.' }
        }

        # ACT
        $actualOutput = @(Invoke-RouterAccessCheck)

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -BeOfType [int]
    }
}
