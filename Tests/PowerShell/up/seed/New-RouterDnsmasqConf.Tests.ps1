BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\seed\New-RouterDnsmasqConf.ps1"

    function ConvertTo-LinuxLineEndings {
        param([string] $Text)
        ($Text -replace "`r`n", "`n").TrimEnd()
    }
}

Describe 'New-RouterDnsmasqConf' {

    It 'builds exactly the fixture config' {

        # ARRANGE
        $expectedConf = ConvertTo-LinuxLineEndings -Text (Get-Content `
            -Path "$PSScriptRoot\fixtures\router-dnsmasq.conf" `
            -Raw)

        # ACT
        $actualConf = ConvertTo-LinuxLineEndings -Text (
            New-RouterDnsmasqConf -ListenAddress '10.10.0.1' -UpstreamDns '8.8.8.8')

        # ASSERT
        $actualConf | Should -Be $expectedConf
    }

    # Without bind-interfaces dnsmasq binds the wildcard,
    # and the workloads' resolver would also answer on the router's upstream side.
    It 'binds the listener to the private interface and address only' {

        # ARRANGE
        $expectedLines = @('interface=priv0', 'bind-interfaces', 'listen-address=10.99.0.1')

        # ACT
        $actualLines = (New-RouterDnsmasqConf -ListenAddress '10.99.0.1' -UpstreamDns '192.168.137.1') -split "`r?`n"

        # ASSERT
        foreach ($expectedLine in $expectedLines) {
            $actualLines | Should -Contain $expectedLine
        }
    }

    It 'forwards to the given resolver and ignores resolv.conf' {

        # ARRANGE
        $expectedLines = @('no-resolv', 'server=192.168.137.1')

        # ACT
        $actualLines = (New-RouterDnsmasqConf -ListenAddress '10.99.0.1' -UpstreamDns '192.168.137.1') -split "`r?`n"

        # ASSERT
        foreach ($expectedLine in $expectedLines) {
            $actualLines | Should -Contain $expectedLine
        }
    }
}
