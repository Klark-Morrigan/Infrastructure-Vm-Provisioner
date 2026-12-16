BeforeAll {

    # The preflight itself, the adapter lookup, the module install, the relay
    # refresh and the notice each have suites of their own; here they are
    # stubbed so only this function's own decisions are under test.
    function Assert-HostNetworkPreflight {
        param(
            [string] $SwitchName,
            [string] $DnsProbeTarget,
            [string] $WanAdapterName,
            [switch] $NoAutoRepair,
            [switch] $AllowInternetRouteFault)
    }

    function Resolve-WanAdapterName { param([string] $WanAdapterName) }
    function Set-RouterSshRelay { param([string] $ConnectAddress) }
    function Install-NetworkModuleOrWarn { param([string] $CheckSubject) }

    function Write-CheckCouldNotRunNotice {
        param(
            $CheckName,
            $ErrorRecord)
    }

    $net = "$PSScriptRoot\..\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network"

    # Constants with no decision in them, so the real readers run.
    . "$net\Get-DefaultIcsRouterAddress.ps1"
    . "$net\Get-IcsHostAddress.ps1"
    . "$net\preflight\Get-PreflightFailureErrorId.ps1"

    . "$net\preflight\Invoke-HostNetworkPreflightCheck.ps1"

    # What Assert-PreflightFindings throws when a check reports FAIL.
    function New-CheckVerdictRecord {
        param($Message)

        [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($Message),
            'HostNetworkPreflightFailed',
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            $null)
    }
}

Describe 'Invoke-HostNetworkPreflightCheck' {

    BeforeEach {

        Mock Write-Host { }
        Mock Write-CheckCouldNotRunNotice { }
        Mock Assert-HostNetworkPreflight { }
        Mock Set-RouterSshRelay { }
        Mock Resolve-WanAdapterName { 'WiFi' }
        Mock Install-NetworkModuleOrWarn { $true }
    }

    It 'runs the preflight read-only against the defaults and returns 0' {

        # ARRANGE
        $expectedExitCode = 0

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $SwitchName -eq 'ExternalSwitch-Shared' `
                    -and $DnsProbeTarget -eq '192.168.137.1' `
                    -and $WanAdapterName -eq 'WiFi' `
                    -and $NoAutoRepair.IsPresent `
                    -and -not $AllowInternetRouteFault.IsPresent
            }
    }

    It 'hands the adapter lookup the name the operator gave' {

        # ACT
        Invoke-HostNetworkPreflightCheck -WanAdapterName 'Ethernet 2'

        # ASSERT
        Should -Invoke Resolve-WanAdapterName `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $WanAdapterName -eq 'Ethernet 2'
            }
    }

    # An empty probe target is how an operator skips the DNS check.
    It 'passes an empty DNS probe target through rather than defaulting it' {

        # ACT
        Invoke-HostNetworkPreflightCheck -DnsProbeTarget ''

        # ASSERT
        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $DnsProbeTarget -eq ''
            }
    }

    It 'passes the internet-route override through' {

        # ACT
        Invoke-HostNetworkPreflightCheck -AllowInternetRouteFault

        # ASSERT
        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $AllowInternetRouteFault.IsPresent
            }
    }

    It 'leaves the relay alone on a read-only run' {

        # ACT
        Invoke-HostNetworkPreflightCheck

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    # The ICS toggle a repair may fire strands the relay, so a repair run
    # re-lays it.
    It 'allows repair and refreshes the relay to the router under -AutoRepair' {

        # ARRANGE
        $expectedExitCode = 0
        $expectedRouterAddress = '192.168.137.11'

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Assert-HostNetworkPreflight `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                -not $NoAutoRepair.IsPresent
            }

        Should -Invoke Set-RouterSshRelay `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $ConnectAddress -eq $expectedRouterAddress
            }
    }

    # Anything the re-lay emitted would otherwise join the return value and
    # turn the exit code into an array.
    It 'keeps the relay''s own output out of the exit code' {

        # ARRANGE
        $expectedExitCode = 0

        Mock Set-RouterSshRelay { 'portproxy laid' }
        Mock Out-Host { }

        # ACT
        $actualOutput = @(Invoke-HostNetworkPreflightCheck -AutoRepair)

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -Be $expectedExitCode
    }

    It 'skips the relay refresh when no router address is given' {

        # ACT
        Invoke-HostNetworkPreflightCheck `
            -AutoRepair `
            -RouterAddress ''

        # ASSERT
        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    It 'returns 1, prints the failure and leaves the relay alone when a check fails' {

        # ARRANGE
        $expectedExitCode = 1
        $expectedLine = 'Host network preflight failed (1 FAIL)'

        Mock Assert-HostNetworkPreflight {
            throw (New-CheckVerdictRecord -Message 'Host network preflight failed (1 FAIL)') }

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }

        Should -Invoke Set-RouterSshRelay `
            -Times 0

        Should -Invoke Write-CheckCouldNotRunNotice `
            -Times 0
    }

    # A missing module is no verdict on the host. Reported as a failed check,
    # it would send an operator to repair networking nobody looked at.
    It 'returns 2, and checks nothing, when the network module cannot be installed' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Install-NetworkModuleOrWarn { $false }

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Resolve-WanAdapterName `
            -Times 0

        Should -Invoke Assert-HostNetworkPreflight `
            -Times 0

        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    It 'installs the network module as a check of the host network' {

        # ACT
        Invoke-HostNetworkPreflightCheck

        # ASSERT
        Should -Invoke Install-NetworkModuleOrWarn `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $CheckSubject -eq 'the host network'
            }
    }

    # An error that is not a check's verdict says the preflight broke.
    # Reported as exit 1 it would read as a faulty host.
    It 'returns 2, with the notice, when the preflight breaks before a verdict' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Assert-HostNetworkPreflight { throw 'Get-VMSwitch is not recognised' }

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Write-CheckCouldNotRunNotice `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $CheckName -eq 'The host network preflight' `
                    -and $ErrorRecord.Exception.Message -eq 'Get-VMSwitch is not recognised'
            }

        Should -Invoke Set-RouterSshRelay `
            -Times 0
    }

    It 'returns 2, with the notice, when the adapter lookup breaks' {

        # ARRANGE
        $expectedExitCode = 2

        Mock Resolve-WanAdapterName { throw 'Get-NetAdapter failed' }

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Write-CheckCouldNotRunNotice `
            -Times 1 `
            -Exactly

        Should -Invoke Assert-HostNetworkPreflight `
            -Times 0
    }

    # The checks passed, so a relay that will not lay is a fault in the host:
    # the controller has no way to the router without it.
    It 'returns 1 and says why when the relay cannot be re-laid' {

        # ARRANGE
        $expectedExitCode = 1
        $expectedLine = 'The relay could not be re-laid: netsh refused the rule'

        Mock Set-RouterSshRelay { throw 'netsh refused the rule' }

        # ACT
        $actualExitCode = Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        $actualExitCode | Should -Be $expectedExitCode

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }

        Should -Invoke Write-CheckCouldNotRunNotice `
            -Times 0
    }

    It 'announces a clean host only when nothing failed' {

        # ARRANGE
        $expectedLine = 'Summary: host network preflight OK.'

        Mock Set-RouterSshRelay { throw 'netsh refused the rule' }

        # ACT
        Invoke-HostNetworkPreflightCheck -AutoRepair

        # ASSERT
        Should -Invoke Write-Host `
            -Times 0 `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }
}
