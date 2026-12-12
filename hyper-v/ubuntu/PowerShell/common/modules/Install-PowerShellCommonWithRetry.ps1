<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Install-PowerShellCommonWithRetry
#
#   Installs Common.PowerShell from PSGallery, retrying a failed attempt.
#
#   Invoke-ModuleInstall has the retry built in, but it lives inside
#   Common.PowerShell, so it cannot install Common.PowerShell itself.
#
#   The defaults are Invoke-ModuleInstall's own:
#   six attempts, waiting 10 s, 20, 40, 80 and 160 between them.
#   That is about five minutes in all: long enough to ride out a PSGallery
#   resolution blip, short enough that a real outage fails the run.
# ---------------------------------------------------------------------------

function Install-PowerShellCommonWithRetry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Version] $MinimumVersion,

        [int] $MaxAttempts = 6,

        [int] $InitialDelaySeconds = 10,

        [int] $MaxDelaySeconds = 300
    )

    $delaySeconds = $InitialDelaySeconds

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {

        try {

            # -ErrorAction Stop turns PSGallery's "Unable to resolve package
            # source", a non-terminating error by default, into one the catch
            # below can retry.
            Install-Module `
                Common.PowerShell `
                -MinimumVersion $MinimumVersion `
                -Scope CurrentUser `
                -Force `
                -AllowClobber `
                -ErrorAction Stop

            return
        }
        catch {

            if ($attempt -ge $MaxAttempts) {
                throw
            }

            Write-Warning (
                "Install-Module Common.PowerShell failed " +
                "(attempt $attempt/$MaxAttempts): " +
                "$($_.Exception.Message). Retrying in ${delaySeconds}s ...")

            Start-Sleep -Seconds $delaySeconds

            $delaySeconds = [Math]::Min(
                $delaySeconds * 2,
                $MaxDelaySeconds)
        }
    }
}
