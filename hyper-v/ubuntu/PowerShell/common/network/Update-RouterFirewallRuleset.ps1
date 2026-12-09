<#
.NOTES
    Do not run this file directly. Dot-sourced by
    scripts\Update-RouterFirewall.ps1.
#>

# ---------------------------------------------------------------------------
# Update-RouterFirewallRuleset
#   Replaces a running router VM's nftables ruleset with the one given, over
#   an already-open SSH session, without rebuilding the VM.
#
#   WHY IT EXISTS. The router's ruleset is written by its cloud-init seed,
#   which only runs when the VM is created. When the ruleset in the seed
#   changes, every router already running keeps the old one, and the router
#   readiness check then fails on it. This brings such a router up to date.
#
#   Steps, in order (throws on the first failure):
#     1. Stage the new ruleset beside the live file.
#     2. Have nft check the staged file without loading it. A ruleset the
#        router's nft rejects never becomes the live file.
#     3. Keep the live file as a backup, put the staged one in its place.
#     4. Load it. nft loads a file as one transaction, so a ruleset that
#        fails to load leaves the running rules as they were.
#
#   The session this runs over stays up: the ruleset accepts established
#   connections first, and it admits SSH from the management host.
#
#   The ruleset travels base64-encoded so no quoting in it can break the
#   command line.
# ---------------------------------------------------------------------------

function Update-RouterFirewallRuleset {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $SshClient,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $VmName,

        # The complete text for /etc/nftables.conf, as New-RouterNftablesConf
        # builds it.
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Ruleset
    )

    $livePath = '/etc/nftables.conf'
    $stagedPath = '/etc/nftables.conf.new'
    $backupPath = '/etc/nftables.conf.bak'

    # The live file is 0755: it has a shebang and is executable by convention.
    $liveFileMode = '0755'

    # Linux line endings: nft reads a CR at a line's end as part of the rule.
    $rulesetBytes = [System.Text.Encoding]::UTF8.GetBytes(
        ($Ruleset -replace "`r`n", "`n"))

    $encodedRuleset = [Convert]::ToBase64String($rulesetBytes)

    Write-Host "  [router-firewall] staging the ruleset on $VmName ..."

    $stage = Invoke-SshClientCommand `
        -SshClient $SshClient `
        -Command "echo '$encodedRuleset' | base64 -d | sudo tee $stagedPath > /dev/null"

    if ($stage.ExitStatus -ne 0) {
        throw "Staging the ruleset on '$VmName' failed (exit $($stage.ExitStatus)): $($stage.Error)"
    }

    $check = Invoke-SshClientCommand `
        -SshClient $SshClient `
        -Command "sudo nft -c -f $stagedPath 2>&1"

    if ($check.ExitStatus -ne 0) {

        Invoke-SshClientCommand `
            -SshClient $SshClient `
            -Command "sudo rm -f $stagedPath" |
            Out-Null

        throw (
            "nft rejected the new ruleset on '$VmName' (exit $($check.ExitStatus)); " +
            "the live ruleset is unchanged. nft said:`n$($check.Output -join "`n")"
        )
    }

    Write-Host "  [router-firewall] [OK] nft accepts the ruleset" -ForegroundColor Green

    $swap = Invoke-SshClientCommand `
        -SshClient $SshClient `
        -Command (
            "sudo cp -p $livePath $backupPath && " +
            "sudo chmod $liveFileMode $stagedPath && " +
            "sudo mv $stagedPath $livePath")

    if ($swap.ExitStatus -ne 0) {
        throw "Replacing $livePath on '$VmName' failed (exit $($swap.ExitStatus)): $($swap.Error)"
    }

    $load = Invoke-SshClientCommand `
        -SshClient $SshClient `
        -Command "sudo nft -f $livePath 2>&1"

    if ($load.ExitStatus -ne 0) {
        throw (
            "Loading $livePath on '$VmName' failed (exit $($load.ExitStatus)); " +
            "the running rules are unchanged and the previous file is at $backupPath. " +
            "nft said:`n$($load.Output -join "`n")"
        )
    }

    Write-Host (
        "  [router-firewall] [OK] ruleset loaded on $VmName; " +
        "previous file kept at $backupPath") `
        -ForegroundColor Green
}
