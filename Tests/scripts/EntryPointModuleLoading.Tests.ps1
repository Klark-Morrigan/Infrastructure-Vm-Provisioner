<#
.SYNOPSIS
    Structural checks of how the manual entry points under scripts\ load
    their PowerShell modules.

.DESCRIPTION
    Each script has top-level side effects (module installs, the work itself,
    an exit), so a test cannot dot-source it. These tests parse the files.

    What the scripts do once loaded is covered beside the function each one
    hands over to.
#>

BeforeDiscovery {

    # Every script in the folder is read, not a list of known ones:
    # the script that loads a module its own way is the one nobody listed.
    #
    # The Run-* scripts are test runners and load no provisioner module.
    #
    $script:entryPoints = Get-ChildItem `
        -Path "$PSScriptRoot\..\..\scripts" `
        -Filter '*.ps1' |
        Where-Object Name -NotLike 'Run-*' |
        ForEach-Object {
            @{
                ScriptName = $_.Name
                ScriptPath = $_.FullName
            }
        }
}

BeforeAll {

    function Get-ScriptCommands {
        param($ScriptPath)

        $tokens = $null
        $parseErrors = $null

        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $ScriptPath,
            [ref] $tokens,
            [ref] $parseErrors)

        if ($parseErrors.Count -gt 0) {
            throw "$ScriptPath has parse errors: $($parseErrors -join '; ')"
        }

        $ast.FindAll(
            {
                param($node)

                $node -is [System.Management.Automation.Language.CommandAst]
            },
            $true)
    }
}

Describe 'Manual entry points - module loading' {

    # A manual entry point is often the first thing run on a host, so nothing
    # else may have installed the versions the provisioner requires.
    # The shared install code is what brings the host up to them.
    It '<ScriptName> dot-sources the shared module install code' -ForEach $script:entryPoints {

        # ARRANGE
        $installFileNames = @(
            'Import-ModuleInstallFunctions.ps1'
            'Install-ModuleDependencies.ps1')

        $dotSourceOperator = [System.Management.Automation.Language.TokenKind]::Dot

        # ACT
        $actualInstallDotSources = @(Get-ScriptCommands -ScriptPath $ScriptPath |
            Where-Object { $_.InvocationOperator -eq $dotSourceOperator } |
            Where-Object {
                $commandText = $_.Extent.Text

                $installFileNames |
                    Where-Object { $commandText.Contains($_) }
            })

        # ASSERT
        $actualInstallDotSources.Count | Should -Be 1
    }

    # A second way in would be a second place to state which version loads.
    It '<ScriptName> neither imports nor installs a module itself' -ForEach $script:entryPoints {

        # ARRANGE
        $moduleLoadingCommands = @(
            'Import-Module'
            'Install-Module'
            'Invoke-ModuleInstall')

        # ACT
        $actualModuleLoads = @(Get-ScriptCommands -ScriptPath $ScriptPath |
            Where-Object { $_.GetCommandName() -in $moduleLoadingCommands })

        # ASSERT
        $actualModuleLoads.Count | Should -Be 0
    }
}
