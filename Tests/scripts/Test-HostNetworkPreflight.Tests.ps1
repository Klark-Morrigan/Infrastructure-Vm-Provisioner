<#
.SYNOPSIS
    Structural wiring checks for scripts\Test-HostNetworkPreflight.ps1.

.DESCRIPTION
    The script has top-level side effects (module installs, the preflight
    itself, an exit), so a test cannot dot-source it. These tests parse the
    file and check how it loads its modules.

    The preflight's behaviour is covered beside Invoke-HostNetworkPreflightCheck
    and Assert-HostNetworkPreflight.
#>

BeforeAll {

    $script:scriptPath = Join-Path `
        $PSScriptRoot `
        '..\..\scripts\Test-HostNetworkPreflight.ps1'

    $tokens = $null
    $parseErrors = $null

    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:scriptPath,
        [ref] $tokens,
        [ref] $parseErrors)

    if ($parseErrors.Count -gt 0) {
        throw "Test-HostNetworkPreflight.ps1 has parse errors: $($parseErrors -join '; ')"
    }

    $script:commands = $ast.FindAll(
        {
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst]
        },
        $true)
}

Describe 'Test-HostNetworkPreflight.ps1 - module loading' {

    # The operator runs this script before provision.ps1, so nothing else has
    # yet installed a module floor that was raised. An import alone fails on
    # such a host; the install has to happen here.
    It 'dot-sources Install-ModuleDependencies.ps1' {

        # ARRANGE
        $installerFileName = 'Install-ModuleDependencies.ps1'
        $dotSourceOperator = [System.Management.Automation.Language.TokenKind]::Dot

        # ACT
        $actualDotSources = @($script:commands | Where-Object {
            $_.InvocationOperator -eq $dotSourceOperator -and
            $_.Extent.Text.Contains($installerFileName)
        })

        # ASSERT
        $actualDotSources.Count | Should -Be 1
    }

    # A second import beside the installer's would be a second place to state
    # which version loads.
    It 'does not import a module itself' {

        # ARRANGE
        $importCommandName = 'Import-Module'

        # ACT
        $actualImports = @($script:commands | Where-Object {
            $_.GetCommandName() -eq $importCommandName
        })

        # ASSERT
        $actualImports.Count | Should -Be 0
    }
}
