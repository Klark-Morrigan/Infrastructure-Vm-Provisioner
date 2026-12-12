<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Stage-ToolchainArtifacts.ps1.
#>

# ---------------------------------------------------------------------------
# Read-ToolchainDesiredState
#   Resolve the loose desired-state as a per-host map { vmName: { jdk_versions,
#   dotnet_sdk_versions, dotnet_tools_tools, powershell_versions } } from
#   whichever source the
#   caller named: a JSON file already in that shape (-ToolchainsConfigPath), or
#   the per-VM VmProvisionerConfig vault projected to it (-SecretSuffix).
#   Exactly one is required.
# ---------------------------------------------------------------------------
function Read-ToolchainDesiredState {
    [CmdletBinding()]
    param(
        [Parameter()] [string] $ConfigPath,
        [Parameter()] [string] $Suffix
    )

    $havePath = -not [string]::IsNullOrWhiteSpace($ConfigPath)
    $haveSuffix = -not [string]::IsNullOrWhiteSpace($Suffix)

    if ($havePath -eq $haveSuffix) {
        throw (
            "Stage-ToolchainArtifacts: supply exactly one of " +
            "-ToolchainsConfigPath or -SecretSuffix."
        )
    }

    if ($havePath) {
        if (-not (Test-Path -LiteralPath $ConfigPath)) {
            throw "Stage-ToolchainArtifacts: config file '$ConfigPath' not found."
        }
        return (Get-Content `
            -LiteralPath $ConfigPath `
            -Raw |
            ConvertFrom-Json)
    }

    # Vault path. Read the per-VM VmProvisionerConfig through its own single
    # "vault -> validated VMs" entry point (Read-VmProvisionerConfig), so the
    # config schema is validated in exactly one place, then project each VM's
    # toolchain fields into a per-host map keyed by vmName. Each host installs
    # only its own toolchains (the playbook looks its entry up by
    # inventory_hostname).
    $vmDefs = Read-VmProvisionerConfig -SecretSuffix $Suffix
    return (ConvertTo-PerVmToolchainConfig -VmConfigs $vmDefs)
}
