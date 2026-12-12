BeforeAll {

    function Install-ProvisionerModules { param([string[]] $ModuleName) }
    function Get-NetworkModuleMinimumVersion { }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Install-NetworkModuleOrWarn.ps1"
}

Describe 'Install-NetworkModuleOrWarn' {

    BeforeEach {

        Mock Write-Host { }
        Mock Out-Host { }
        Mock Install-ProvisionerModules { }
        Mock Get-NetworkModuleMinimumVersion { '9.9.9' }
    }

    It 'installs the network module alone and lets the check go ahead' {

        # ACT
        $actualCanCheck = Install-NetworkModuleOrWarn -CheckSubject 'the router SSH relay'

        # ASSERT
        $actualCanCheck | Should -BeTrue

        Should -Invoke Install-ProvisionerModules `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                @($ModuleName).Count -eq 1 `
                    -and $ModuleName[0] -eq 'Infrastructure.Network.Windows'
            }
    }

    It 'stays silent when the install succeeds' {

        # ACT
        Install-NetworkModuleOrWarn -CheckSubject 'the router SSH relay'

        # ASSERT
        Should -Invoke Write-Host `
            -Times 0
    }

    # A missing module is no verdict on the host. Thrown, it would read as a
    # fault and send an operator to repair networking nobody looked at.
    It 'holds the check back, without throwing, when the install fails' {

        # ARRANGE
        Mock Install-ProvisionerModules { throw 'PSGallery is unreachable' }

        # ACT
        $actualCanCheck = Install-NetworkModuleOrWarn -CheckSubject 'the router SSH relay'

        # ASSERT
        $actualCanCheck | Should -BeFalse
    }

    It 'names the check, the version it needed and the reason when the install fails' {

        # ARRANGE
        $expectedHeadline =
            'Cannot check the router SSH relay: Infrastructure.Network.Windows ' +
            '9.9.9 or later could not be installed.'

        $expectedReason = 'PSGallery is unreachable'

        $expectedAdvice =
            'This says nothing about the router SSH relay. ' +
            'Restore access to PSGallery and re-run.'

        Mock Install-ProvisionerModules { throw 'PSGallery is unreachable' }

        # ACT
        Install-NetworkModuleOrWarn -CheckSubject 'the router SSH relay'

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedHeadline
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedReason
            }

        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedAdvice
            }
    }

    # The caller branches on the answer:
    # anything the install emitted would turn it into an array.
    It 'returns the answer alone when the install writes output' {

        # ARRANGE
        Mock Install-ProvisionerModules { 'a line the install emitted' }

        # ACT
        $actualOutput = @(Install-NetworkModuleOrWarn -CheckSubject 'the router SSH relay')

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -BeTrue
    }
}
