# PSAvoidOverwritingBuiltInCmdlets is suppressed file-wide:
# the BeforeAll stub deliberately shadows Install-Module.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidOverwritingBuiltInCmdlets', '',
    Justification = 'Test stub deliberately shadows a built-in as a Pester mock seam')]
param()

BeforeAll {

    # Stands in for PowerShellGet's cmdlet so no test reaches PSGallery.
    function Install-Module {
        [CmdletBinding()]
        param(
            $Name,
            $MinimumVersion,
            $Scope,
            [switch] $Force,
            [switch] $AllowClobber)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\modules\Install-PowerShellCommonWithRetry.ps1"
}

Describe 'Install-PowerShellCommonWithRetry' {

    BeforeEach {

        $script:installAttempts = 0
        $script:waitsInSeconds = [System.Collections.Generic.List[int]]::new()

        Mock Write-Warning { }
        Mock Start-Sleep { $script:waitsInSeconds.Add($Seconds) }
    }

    It 'installs once, without waiting, when the first attempt succeeds' {

        # ARRANGE
        Mock Install-Module { }

        # ACT
        Install-PowerShellCommonWithRetry -MinimumVersion '9.3.0'

        # ASSERT
        Should -Invoke Install-Module `
            -Times 1 `
            -Exactly

        Should -Invoke Start-Sleep `
            -Times 0
    }

    It 'asks PSGallery for the given version or later, for the current user' {

        # ARRANGE
        Mock Install-Module { }

        # ACT
        Install-PowerShellCommonWithRetry -MinimumVersion '9.3.0'

        # ASSERT
        Should -Invoke Install-Module `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Name -eq 'Common.PowerShell' `
                    -and $MinimumVersion -eq [Version] '9.3.0' `
                    -and $Scope -eq 'CurrentUser' `
                    -and $Force `
                    -and $AllowClobber `
                    -and $ErrorAction -eq 'Stop'
            }
    }

    It 'retries a failed attempt, doubling the wait each time' {

        # ARRANGE
        $expectedWaitsInSeconds = @(10, 20, 40)

        Mock Install-Module {

            $script:installAttempts++

            if ($script:installAttempts -le 3) {
                throw 'Unable to resolve package source'
            }
        }

        # ACT
        Install-PowerShellCommonWithRetry -MinimumVersion '9.3.0'

        # ASSERT
        $script:installAttempts | Should -Be 4
        $script:waitsInSeconds | Should -Be $expectedWaitsInSeconds
    }

    It 'never waits longer than the cap' {

        # ARRANGE
        $expectedWaitsInSeconds = @(200, 300, 300)

        Mock Install-Module {

            $script:installAttempts++

            if ($script:installAttempts -le 3) {
                throw 'Unable to resolve package source'
            }
        }

        # ACT
        Install-PowerShellCommonWithRetry `
            -MinimumVersion '9.3.0' `
            -InitialDelaySeconds 200 `
            -MaxDelaySeconds 300

        # ASSERT
        $script:waitsInSeconds | Should -Be $expectedWaitsInSeconds
    }

    It 'warns with the attempt and the reason before each retry' {

        # ARRANGE
        $expectedWarning =
            'Install-Module Common.PowerShell failed (attempt 1/6): ' +
            'Unable to resolve package source. Retrying in 10s ...'

        Mock Install-Module {

            $script:installAttempts++

            if ($script:installAttempts -eq 1) {
                throw 'Unable to resolve package source'
            }
        }

        # ACT
        Install-PowerShellCommonWithRetry -MinimumVersion '9.3.0'

        # ASSERT
        Should -Invoke Write-Warning `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Message -eq $expectedWarning
            }
    }

    # A real outage has to fail the run rather than wait for ever, and the
    # last wait would be wasted: nothing follows it.
    It 'gives up with the last failure after the final attempt' {

        # ARRANGE
        $expectedWaitsInSeconds = @(10, 20)

        Mock Install-Module {

            $script:installAttempts++

            throw "PSGallery is down (attempt $script:installAttempts)"
        }

        # ACT
        $actualError = { Install-PowerShellCommonWithRetry `
            -MinimumVersion '9.3.0' `
            -MaxAttempts 3 } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be 'PSGallery is down (attempt 3)'

        $script:waitsInSeconds |
            Should -Be $expectedWaitsInSeconds
    }
}
