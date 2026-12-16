<#
.NOTES
    Do not run this file directly. Dot-sourced by Import-PreflightFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Assert-PreflightFindings
#   Multi-line throw consolidating every FAIL finding into a single
#   operator-facing error. Each finding's Detail is the "what to do"
#   hint so the message is actionable, not just a count. No-op when
#   no FAILs are present (callers don't have to branch).
# ---------------------------------------------------------------------------

function Assert-PreflightFindings {
    [CmdletBinding()]
    param(
        # AllowEmptyCollection because Mandatory alone rejects an empty list
        # at bind time - which would turn "nothing to report" into a parameter
        # error, the opposite of the no-op contract above.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[object]] $Findings,

        [Parameter(Mandatory)]
        [string] $SwitchName
    )

    $fails = @($Findings | Where-Object Status -eq 'FAIL')
    if ($fails.Count -gt 0) {
        $details = ($fails | ForEach-Object {
            "    - $($_.Label): $($_.Detail)"
        }) -join "`n"
        $message =
            "Host network preflight failed for switch '$SwitchName' " +
            "($($fails.Count) FAIL):`n$details"

        # Thrown as a record with its own error ID,
        # so a caller can tell this verdict from a preflight that broke.
        throw [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($message),
            (Get-PreflightFailureErrorId),
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            $SwitchName)
    }
}
