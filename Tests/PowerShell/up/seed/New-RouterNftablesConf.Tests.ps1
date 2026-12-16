BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\up\seed\New-RouterNftablesConf.ps1"

    # Line endings differ between a checked-out fixture and a here-string;
    # the ruleset's meaning does not.
    function ConvertTo-LinuxLineEndings {
        param([string] $Text)
        ($Text -replace "`r`n", "`n").TrimEnd()
    }
}

Describe 'New-RouterNftablesConf' {

    # The fixture is the contract for the whole ruleset, so a change to any
    # rule shows up as a fixture diff rather than buried in a regex.
    It 'builds exactly the fixture ruleset for a management address' {

        # ARRANGE
        $expectedRuleset = ConvertTo-LinuxLineEndings -Text (Get-Content `
            -Path "$PSScriptRoot\fixtures\router-nftables.conf" `
            -Raw)

        # ACT
        $actualRuleset = ConvertTo-LinuxLineEndings -Text (
            New-RouterNftablesConf -ManagementAddress '192.168.1.1')

        # ASSERT
        $actualRuleset | Should -Be $expectedRuleset
    }

    # A router's password sshd must not be open to every source that can
    # reach its upstream side.
    It 'admits SSH and ping on ext0 only from the management address' {

        # ARRANGE
        $expectedSshRule = 'iifname "ext0" ip saddr 192.168.137.1 tcp dport 22 accept'
        $expectedPingRule = 'iifname "ext0" ip saddr 192.168.137.1 icmp type echo-request accept'

        # ACT
        $actualRuleset = New-RouterNftablesConf -ManagementAddress '192.168.137.1'

        # ASSERT
        $actualRuleset | Should -Match ([regex]::Escape($expectedSshRule))
        $actualRuleset | Should -Match ([regex]::Escape($expectedPingRule))
    }

    # With no management host to name, SSH cannot be narrowed to one source.
    # The input chain still drops everything it does not list.
    It 'leaves SSH on ext0 open to any source when no management address is given' {

        # ARRANGE
        $expectedSshRule = 'iifname "ext0" tcp dport 22 accept'
        $expectedPolicy = 'hook input priority filter; policy drop;'

        # ACT
        $actualRuleset = New-RouterNftablesConf

        # ASSERT
        $actualRuleset | Should -Match ([regex]::Escape($expectedSshRule))
        $actualRuleset | Should -Match ([regex]::Escape($expectedPolicy))
        $actualRuleset | Should -Not -Match 'ip saddr'
    }

    # The workloads behind the router must stay unreachable from upstream,
    # whatever the input chain admits.
    It 'forwards from ext0 to priv0 only for established connections' {

        # ARRANGE
        $expectedPolicy = 'hook forward priority filter; policy drop;'
        $expectedReplyRule = 'iifname "ext0" oifname "priv0" ct state established,related accept'

        # ACT
        $actualRuleset = New-RouterNftablesConf -ManagementAddress '192.168.137.1'

        # ASSERT
        $actualRuleset | Should -Match ([regex]::Escape($expectedPolicy))
        $actualRuleset | Should -Match ([regex]::Escape($expectedReplyRule))
    }

    # nft takes the file as a script: without the flush, loading it again
    # would add the rules a second time instead of replacing them.
    It 'starts by flushing the ruleset' {

        # ARRANGE
        $expectedOpening = '^#!/usr/sbin/nft -f\s+flush ruleset'

        # ACT
        $actualRuleset = New-RouterNftablesConf -ManagementAddress '192.168.137.1'

        # ASSERT
        $actualRuleset | Should -Match $expectedOpening
    }
}
