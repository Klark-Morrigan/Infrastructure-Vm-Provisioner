<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1,
    after Get-NetworkModuleMinimumVersion.ps1.
#>

# ---------------------------------------------------------------------------
# Get-ProvisionerModuleRequirements
#
#   The PSGallery modules the provisioner installs through
#   Invoke-ModuleInstall, in install order, each with the lowest version the
#   provisioner works with.
#
#   One list, so every entry point installs the same versions,
#   and an entry point that needs one module can ask for it by name.
#
#   Common.PowerShell is not in it: it supplies Invoke-ModuleInstall,
#   so Install-CommonPowerShellModule installs it before any of these.
#
#   A module with no MinimumVersion is installed only when it is missing.
# ---------------------------------------------------------------------------

function Get-ProvisionerModuleRequirements {
    [CmdletBinding()]
    [OutputType([object[]])]
    param()

    @(
        # The SSH clients, the VM file server and the readiness probes.
        #
        # Test-VmSshCredential, the newest of them the provisioner calls,
        # ships in 1.3.0: the router credential gate in create-vm.ps1.
        #
        [PSCustomObject] @{
            ModuleName = 'Infrastructure.HyperV'
            MinimumVersion = '1.3.0'
        }

        # The host network checks and the router SSH relay.
        #
        # The module requires Infrastructure.Wsl, so installing it alone
        # brings that in too.
        #
        [PSCustomObject] @{
            ModuleName = 'Infrastructure.Network.Windows'
            MinimumVersion = Get-NetworkModuleMinimumVersion
        }

        # Invoke-WslShell, Assert-Wsl2Ready and Assert-WslHasBash:
        # the gates for any flow that goes through WSL.
        [PSCustomObject] @{
            ModuleName = 'Infrastructure.Wsl'
            MinimumVersion = '0.1.0'
        }

        # Loaded only for its bundled Renci.SshNet.dll,
        # the SSH.NET types New-VmSshClient creates.
        #
        # Its own cmdlets are not used: Posh-SSH 3.x drops algorithm entries,
        # which breaks key exchange against OpenSSH 9.x on Ubuntu 24.04.
        #
        [PSCustomObject] @{
            ModuleName = 'Posh-SSH'
            MinimumVersion = $null
        }

        # setup-secrets.ps1 seeds the vault with it.
        #
        # The SecretManagement provider modules are not listed:
        # provision.ps1 imports them and expects them on the machine already.
        #
        [PSCustomObject] @{
            ModuleName = 'Infrastructure.Secrets'
            MinimumVersion = '3.0.1'
        }
    )
}
