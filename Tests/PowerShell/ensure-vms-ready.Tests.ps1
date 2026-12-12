<#
.SYNOPSIS
    Structural checks for ensure-vms-ready.ps1.

.DESCRIPTION
    The script installs modules and exits, so a test cannot run it.
    These tests parse the file and check that it hands its one parameter to
    Invoke-FleetReadinessCheck and exits with what that returns.

    The fleet readiness check itself is covered by
    common\ssh\Invoke-FleetReadinessCheck.Tests.ps1 and
    common\Invoke-FleetReadinessCheck.IntegrationTests.Tests.ps1.
#>

BeforeAll {

    $scriptPath = Join-Path `
        $PSScriptRoot `
        '..\..\hyper-v\ubuntu\PowerShell\ensure-vms-ready.ps1'

    $tokens = $null
    $parseErrors = $null

    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $scriptPath,
        [ref] $tokens,
        [ref] $parseErrors)

    if ($parseErrors.Count -gt 0) {
        throw "ensure-vms-ready.ps1 has parse errors: $($parseErrors -join '; ')"
    }

    $script:commands = $script:ast.FindAll(
        {
            param($node)

            $node -is [System.Management.Automation.Language.CommandAst]
        },
        $true)
}

Describe 'ensure-vms-ready.ps1 - wiring' {

    It 'dot-sources every function the check calls' {

        # ARRANGE
        $expectedFileNames = @(
            'Group-VmsByEnvironment.ps1'
            'Read-VmProvisionerConfig.ps1'
            'Get-HostNetworkRepairCommand.ps1'
            'Resolve-ExistingRouterIp.ps1'
            'Test-FleetRouterRelay.ps1'
            'Invoke-VmFleetPowerOn.ps1'
            'Write-FleetPowerOnReport.ps1'
            'Invoke-FleetReadinessCheck.ps1'
            'Resolve-FleetReadiness.ps1'
            'Resolve-VmReadinessStatus.ps1'
            'Write-FleetReadinessReport.ps1')

        $dotSourceOperator = [System.Management.Automation.Language.TokenKind]::Dot

        # ACT
        $actualDotSourceText = @($script:commands |
            Where-Object { $_.InvocationOperator -eq $dotSourceOperator } |
            ForEach-Object { $_.Extent.Text }) -join "`n"

        # ASSERT
        foreach ($fileName in $expectedFileNames) {

            $actualDotSourceText |
                Should -BeLike "*\$fileName*" `
                -Because "$fileName defines a function the check calls"
        }
    }

    It 'exits with what Invoke-FleetReadinessCheck returns for the script''s suffix' {

        # ARRANGE
        $expectedExitStatement = 'exit (Invoke-FleetReadinessCheck -SecretSuffix $SecretSuffix)'

        # ACT
        $actualExitStatements = @($script:ast.FindAll(
                {
                    param($node)

                    $node -is [System.Management.Automation.Language.ExitStatementAst]
                },
                $true) |
            ForEach-Object { $_.Extent.Text })

        # ASSERT
        $actualExitStatements | Should -Be @($expectedExitStatement)
    }

    It 'declares -SecretSuffix as a mandatory parameter' {

        # ACT
        $actualParameter = $script:ast.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'SecretSuffix' }

        $actualIsMandatory = @($actualParameter.Attributes |
            Where-Object {
                $_.TypeName.Name -eq 'Parameter' `
                    -and ($_.NamedArguments.ArgumentName -contains 'Mandatory')
            }).Count -gt 0

        # ASSERT
        $actualIsMandatory | Should -BeTrue
    }
}
