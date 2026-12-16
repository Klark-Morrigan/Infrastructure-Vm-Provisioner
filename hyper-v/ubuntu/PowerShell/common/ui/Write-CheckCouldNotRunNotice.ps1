<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by the manual check scripts.
#>

# ---------------------------------------------------------------------------
# Write-CheckCouldNotRunNotice
#
#   Tells the operator that a manual check broke before it reached a verdict,
#   with the error and where it was raised.
#
#   The position is printed because the operator sees only an exit code
#   otherwise, and "could not run" with no location cannot be acted on.
# ---------------------------------------------------------------------------

function Write-CheckCouldNotRunNotice {
    [CmdletBinding()]
    param(
        # The check as it reads before "could not run",
        # such as "The host network preflight".
        [Parameter(Mandatory)]
        [string] $CheckName,

        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord] $ErrorRecord
    )

    Write-Host ""

    Write-Host `
        "$CheckName could not run: $($ErrorRecord.Exception.Message)" `
        -ForegroundColor Red

    Write-Host `
        $ErrorRecord.ScriptStackTrace `
        -ForegroundColor DarkGray

    Write-Host `
        "This is no verdict on what it checks." `
        -ForegroundColor Yellow
}
