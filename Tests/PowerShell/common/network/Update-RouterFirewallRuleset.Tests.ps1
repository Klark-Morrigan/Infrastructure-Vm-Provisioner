BeforeAll {

    # Pester needs the dependent command to exist before mocking.
    function Invoke-SshClientCommand { param($SshClient, $Command) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\network\Update-RouterFirewallRuleset.ps1"

    $script:Client = [PSCustomObject]@{ Connected = $true }

    function New-SshResult {
        param([int] $ExitStatus = 0, $Output = '', [string] $ErrorText = '')
        [PSCustomObject]@{ Output = $Output; ExitStatus = $ExitStatus; Error = $ErrorText }
    }

    # Records every command in order, and answers each from $script:answers
    # (a pattern-to-result map); anything unmatched succeeds.
    function Set-RecordingSshMock {
        param([hashtable] $Answers = @{})

        $script:commands = @()
        $script:answers = $Answers

        Mock Invoke-SshClientCommand {
            param($SshClient, $Command)

            $script:commands += $Command

            foreach ($pattern in $script:answers.Keys) {
                if ($Command -like $pattern) {
                    return $script:answers[$pattern]
                }
            }

            New-SshResult
        }
    }

    function Invoke-Update {
        Update-RouterFirewallRuleset `
            -SshClient $script:Client `
            -VmName 'router-e2e' `
            -Ruleset "flush ruleset`r`ntable inet filter { }"
    }
}

Describe 'Update-RouterFirewallRuleset' {

    It 'stages, checks, swaps and loads the ruleset, in that order' {

        # ARRANGE
        $expectedCommandPatterns = @(
            '*base64 -d | sudo tee /etc/nftables.conf.new*'
            'sudo nft -c -f /etc/nftables.conf.new*'
            'sudo cp -p /etc/nftables.conf /etc/nftables.conf.bak*sudo mv /etc/nftables.conf.new /etc/nftables.conf'
            'sudo nft -f /etc/nftables.conf*'
        )

        Set-RecordingSshMock

        # ACT
        Invoke-Update
        $actualCommands = $script:commands

        # ASSERT
        $actualCommands.Count | Should -Be $expectedCommandPatterns.Count

        for ($index = 0; $index -lt $expectedCommandPatterns.Count; $index++) {
            $actualCommands[$index] | Should -BeLike $expectedCommandPatterns[$index]
        }
    }

    # nft reads a CR at a line's end as part of the rule, so the text a
    # Windows here-string produced must reach the router with LF endings.
    It 'sends the ruleset with Linux line endings' {

        # ARRANGE
        $expectedRuleset = "flush ruleset`ntable inet filter { }"

        Set-RecordingSshMock

        # ACT
        Invoke-Update

        $stagingCommand = $script:commands[0]
        $encoded = [regex]::Match($stagingCommand, "echo '([A-Za-z0-9+/=]+)'").Groups[1].Value
        $actualRuleset = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded))

        # ASSERT
        $actualRuleset | Should -BeExactly $expectedRuleset
    }

    # A ruleset the router's nft rejects must never become the live file:
    # the next boot would load it and come up without a firewall.
    It 'throws, removes the staged file and leaves the live file alone when nft rejects the ruleset' {

        # ARRANGE
        $expectedMessage = "*nft rejected the new ruleset on 'router-e2e'*live ruleset is unchanged*syntax error*"

        Set-RecordingSshMock -Answers @{
            'sudo nft -c -f*' = (New-SshResult -ExitStatus 1 -Output 'syntax error, unexpected newline')
        }

        # ACT
        $actualCall = { Invoke-Update }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage

        $script:commands | Should -Contain 'sudo rm -f /etc/nftables.conf.new'
        ($script:commands -like '*sudo mv*').Count | Should -Be 0
        ($script:commands -like 'sudo nft -f /etc/nftables.conf*').Count | Should -Be 0
    }

    It 'throws and does not check the ruleset when staging fails' {

        # ARRANGE
        $expectedMessage = "*Staging the ruleset on 'router-e2e' failed (exit 1)*permission denied*"

        Set-RecordingSshMock -Answers @{
            '*sudo tee*' = (New-SshResult -ExitStatus 1 -ErrorText 'permission denied')
        }

        # ACT
        $actualCall = { Invoke-Update }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage

        ($script:commands -like 'sudo nft*').Count | Should -Be 0
    }

    It 'throws and does not load when the live file cannot be replaced' {

        # ARRANGE
        $expectedMessage = "*Replacing /etc/nftables.conf on 'router-e2e' failed (exit 1)*"

        Set-RecordingSshMock -Answers @{
            'sudo cp -p*' = (New-SshResult -ExitStatus 1 -ErrorText 'read-only file system')
        }

        # ACT
        $actualCall = { Invoke-Update }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage

        ($script:commands -like 'sudo nft -f /etc/nftables.conf*').Count | Should -Be 0
    }

    # nft loads a file as one transaction, so the running rules are intact;
    # the message has to say so, and where the previous file went.
    It 'throws naming the backup when the load fails' {

        # ARRANGE
        $expectedMessage = "*Loading /etc/nftables.conf on 'router-e2e' failed*previous file is at /etc/nftables.conf.bak*"

        Set-RecordingSshMock -Answers @{
            'sudo nft -f /etc/nftables.conf*' = (New-SshResult -ExitStatus 1 -Output 'Error: Could not process rule')
        }

        # ACT
        $actualCall = { Invoke-Update }

        # ASSERT
        $actualCall | Should -Throw -ExpectedMessage $expectedMessage
    }
}
