BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\ui\Write-CheckCouldNotRunNotice.ps1"

    # A record caught from a real throw, so it carries a script stack trace
    # the way one caught in production does.
    function New-CaughtErrorRecord {
        param($Message)

        try {
            throw $Message
        }
        catch {
            $_
        }
    }
}

Describe 'Write-CheckCouldNotRunNotice' {

    BeforeEach {

        Mock Write-Host { }
    }

    It 'names the check and the error' {

        # ARRANGE
        $expectedLine = 'The host network preflight could not run: Get-VMSwitch is not recognised'

        $errorRecord = New-CaughtErrorRecord -Message 'Get-VMSwitch is not recognised'

        # ACT
        Write-CheckCouldNotRunNotice `
            -CheckName 'The host network preflight' `
            -ErrorRecord $errorRecord

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }

    # An exit code alone gives the operator nothing to act on.
    It 'prints where the error was raised' {

        # ARRANGE
        $errorRecord = New-CaughtErrorRecord -Message 'Get-VMSwitch is not recognised'

        # ACT
        Write-CheckCouldNotRunNotice `
            -CheckName 'The host network preflight' `
            -ErrorRecord $errorRecord

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -like 'at New-CaughtErrorRecord*'
            }
    }

    It 'says the failure is no verdict on what was checked' {

        # ARRANGE
        $expectedLine = 'This is no verdict on what it checks.'

        $errorRecord = New-CaughtErrorRecord -Message 'Get-VMSwitch is not recognised'

        # ACT
        Write-CheckCouldNotRunNotice `
            -CheckName 'The host network preflight' `
            -ErrorRecord $errorRecord

        # ASSERT
        Should -Invoke Write-Host `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Object -eq $expectedLine
            }
    }
}
