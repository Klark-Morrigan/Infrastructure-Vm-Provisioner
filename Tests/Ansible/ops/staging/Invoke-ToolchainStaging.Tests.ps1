BeforeAll {

    # Every collaborator has a suite of its own; here they are stubbed so only
    # the orchestration is under test.
    function Assert-RouterRelayForStaging { }
    function Resolve-PowerShellRelease { param($Version) }

    function Read-ToolchainDesiredState {
        param(
            $ConfigPath,
            $Suffix)
    }

    function Save-VerifiedArtifact {
        param(
            $Url,
            $Destination,
            $ExpectedHashHex,
            $Algorithm,
            $ResolvedVersion)
    }

    function Resolve-AdoptiumRelease {
        param(
            $Vendor,
            $Version)
    }

    function Resolve-DotnetSdkRelease {
        param(
            $Channel,
            $RequestedVersion)
    }

    function Resolve-NugetPackageHash {
        param(
            $Id,
            $Version)
    }

    $staging = "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging"

    # A field reader with no decision of its own, so the real one runs.
    . "$staging\Get-ToolchainArrayField.ps1"

    . "$staging\Invoke-ToolchainStaging.ps1"

    function Invoke-Staging {

        Invoke-ToolchainStaging `
            -ConfigPath 'C:\toolchains.json' `
            -StagingDirectory 'C:\staging' `
            -ResolvedConfigOut 'C:\staging\resolved.json'
    }

    # One host's desired toolchains; a section left out stages nothing.
    function New-HostToolchains {
        param(
            $JdkVersions = @(),
            $DotnetSdkVersions = @(),
            $DotnetTools = @(),
            $PowerShellVersions = @())

        [PSCustomObject] @{
            jdk_versions = $JdkVersions
            dotnet_sdk_versions = $DotnetSdkVersions
            dotnet_tools_tools = $DotnetTools
            powershell_versions = $PowerShellVersions
        }
    }
}

Describe 'Invoke-ToolchainStaging' {

    BeforeEach {

        $script:stepsInOrder = [System.Collections.Generic.List[string]]::new()

        Mock Assert-RouterRelayForStaging { $script:stepsInOrder.Add('relay check') }
        Mock New-Item { $script:stepsInOrder.Add('staging directory') }

        Mock Read-ToolchainDesiredState {

            $script:stepsInOrder.Add('desired state')

            [PSCustomObject] @{}
        }

        Mock Set-Content { }
        Mock Save-VerifiedArtifact { }

        Mock Resolve-AdoptiumRelease {
            @{
                ResolvedVersion = '21.0.5+11'
                Sha256 = 'JDKHASH'
                DownloadUrl = 'https://example.invalid/jdk/OpenJDK21U.tar.gz'
                ArchiveName = 'OpenJDK21U-jdk_x64_linux_hotspot_21.0.5_11.tar.gz'
            }
        }

        Mock Resolve-DotnetSdkRelease {
            @{
                ResolvedVersion = '10.0.100'
                Sha512 = 'SDKHASH'
                DownloadUrl = 'https://example.invalid/sdk/dotnet-sdk-10.0.100-linux-x64.tar.gz'
            }
        }

        Mock Resolve-NugetPackageHash {
            [PSCustomObject] @{
                HashHex = 'TOOLHASH'
                SourceUrl = 'https://example.invalid/tool/some.tool.1.2.3.nupkg'
            }
        }

        Mock Resolve-PowerShellRelease {
            @{
                ResolvedVersion = '7.6.4'
                Sha256 = 'PWSHHASH'
                DownloadUrl = 'https://example.invalid/pwsh/powershell-7.6.4-linux-x64.tar.gz'
                ArchiveName = 'powershell-7.6.4-linux-x64.tar.gz'
            }
        }
    }

    # A broken relay must stop the run before anything is spent on it.
    It 'checks the relay before it creates the staging directory or reads the desired state' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'relay check'
            'staging directory'
            'desired state')

        # ACT
        Invoke-Staging

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'creates nothing and reads nothing when the relay check refuses' {

        # ARRANGE
        Mock Assert-RouterRelayForStaging { throw 'relay is not usable' }

        # ACT
        $actualError = { Invoke-Staging } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be 'relay is not usable'

        Should -Invoke New-Item `
            -Times 0

        Should -Invoke Read-ToolchainDesiredState `
            -Times 0
    }

    It 'passes the caller''s source on to the desired-state reader' {

        # ACT
        Invoke-ToolchainStaging `
            -Suffix 'Production' `
            -StagingDirectory 'C:\staging'

        # ASSERT
        Should -Invoke Read-ToolchainDesiredState `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Suffix -eq 'Production' `
                    -and -not $ConfigPath
            }
    }

    # A fleet that asks for no toolchain still has to hand the wrapper its
    # three lines, or the wrapper cannot tell an empty run from a failed one.
    It 'emits the three contract lines for a fleet that wants nothing' {

        # ARRANGE
        $expectedStagingVersionPattern = '^STAGING_VERSION=[0-9a-f]{12}$'

        # ACT
        $actualLines = @(Invoke-Staging)

        # ASSERT
        $actualLines.Count | Should -Be 3
        $actualLines[0] | Should -Be 'STAGING_DIR=C:\staging'
        $actualLines[1] | Should -Match $expectedStagingVersionPattern
        $actualLines[2] | Should -Be 'RESOLVED_CONFIG=C:\staging\resolved.json'
    }

    It 'puts the resolved document inside the staging directory by default' {

        # ACT
        $actualLines = @(Invoke-ToolchainStaging `
            -ConfigPath 'C:\toolchains.json' `
            -StagingDirectory 'C:\staging')

        # ASSERT
        $actualLines[2] | Should -Be 'RESOLVED_CONFIG=C:\staging\resolved-toolchains.json'
    }

    It 'gives the same staging version to the same pins' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -JdkVersions @('21')
            }
        }

        # ACT
        $actualFirstRun = @(Invoke-Staging)
        $actualSecondRun = @(Invoke-Staging)

        # ASSERT
        $actualSecondRun[1] | Should -Be $actualFirstRun[1]
    }

    It 'stages a JDK under the archive name the role pulls by, checked as SHA-256' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -JdkVersions @('21')
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Resolve-AdoptiumRelease `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Vendor -eq 'temurin' `
                    -and $Version -eq '21'
            }

        Should -Invoke Save-VerifiedArtifact `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Url -eq 'https://example.invalid/jdk/OpenJDK21U.tar.gz' `
                    -and $Destination -eq 'C:\staging\OpenJDK21U-jdk_x64_linux_hotspot_21.0.5_11.tar.gz' `
                    -and $ExpectedHashHex -eq 'JDKHASH' `
                    -and $Algorithm -eq 'SHA256' `
                    -and $ResolvedVersion -eq '21.0.5+11'
            }
    }

    # The role resolves again on the VM.
    # Handed the loose "21", it could pick a newer build than the one staged.
    It 'pins the resolved JDK build, not the loose version, under its host' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -JdkVersions @('21')
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $LiteralPath -eq 'C:\staging\resolved.json' `
                    -and $Value -like '*"toolchains_resolved_by_host"*' `
                    -and $Value -like '*"node-01"*' `
                    -and $Value -like '*"21.0.5+11"*'
            }
    }

    # The SDK role derives its archive name from the download URL's last part.
    It 'stages a .NET SDK under its download file name, checked as SHA-512' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {

            $sdk = [PSCustomObject] @{
                channel = '10.0'
                version = '10.0'
            }

            [PSCustomObject] @{
                'node-01' = New-HostToolchains -DotnetSdkVersions @($sdk)
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Resolve-DotnetSdkRelease `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Channel -eq '10.0' `
                    -and $RequestedVersion -eq '10.0'
            }

        Should -Invoke Save-VerifiedArtifact `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Destination -eq 'C:\staging\dotnet-sdk-10.0.100-linux-x64.tar.gz' `
                    -and $ExpectedHashHex -eq 'SDKHASH' `
                    -and $Algorithm -eq 'SHA512' `
                    -and $ResolvedVersion -eq '10.0.100'
            }

        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Value -like '*"channel": "10.0"*' `
                    -and $Value -like '*"version": "10.0.100"*'
            }
    }

    It 'stages a .NET tool as dotnet-tool-<id>-<version>.nupkg, checked as SHA-512' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {

            $tool = [PSCustomObject] @{
                id = 'some.tool'
                version = '1.2.3'
            }

            [PSCustomObject] @{
                'node-01' = New-HostToolchains -DotnetTools @($tool)
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Resolve-NugetPackageHash `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Id -eq 'some.tool' `
                    -and $Version -eq '1.2.3'
            }

        Should -Invoke Save-VerifiedArtifact `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Url -eq 'https://example.invalid/tool/some.tool.1.2.3.nupkg' `
                    -and $Destination -eq 'C:\staging\dotnet-tool-some.tool-1.2.3.nupkg' `
                    -and $ExpectedHashHex -eq 'TOOLHASH' `
                    -and $Algorithm -eq 'SHA512' `
                    -and $ResolvedVersion -eq '1.2.3'
            }
    }

    # The powershell role builds its archive name from the version it is
    # given and rejects a loose one, so the resolved version is its only input.
    It 'stages PowerShell under its archive name and pins the resolved version' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -PowerShellVersions @('7.6')
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Save-VerifiedArtifact `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Destination -eq 'C:\staging\powershell-7.6.4-linux-x64.tar.gz' `
                    -and $ExpectedHashHex -eq 'PWSHHASH' `
                    -and $Algorithm -eq 'SHA256' `
                    -and $ResolvedVersion -eq '7.6.4'
            }

        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Value -like '*"powershell_versions"*' `
                    -and $Value -like '*"7.6.4"*'
            }
    }

    # One upstream lookup and one download, however many hosts share the pin:
    # the release APIs ration unauthenticated calls.
    It 'resolves and stages a pin two hosts share once, and pins it for both' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -JdkVersions @('21')
                'node-02' = New-HostToolchains -JdkVersions @('21')
            }
        }

        # ACT
        Invoke-Staging

        # ASSERT
        Should -Invoke Resolve-AdoptiumRelease `
            -Times 1 `
            -Exactly

        Should -Invoke Save-VerifiedArtifact `
            -Times 1 `
            -Exactly

        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Value -like '*"node-01"*' `
                    -and $Value -like '*"node-02"*'
            }
    }

    # A failed checksum has to leave no resolved document behind:
    # the document is what the roles install from.
    It 'writes no resolved document when an artifact fails verification' {

        # ARRANGE
        Mock Read-ToolchainDesiredState {
            [PSCustomObject] @{
                'node-01' = New-HostToolchains -JdkVersions @('21')
            }
        }

        Mock Save-VerifiedArtifact { throw 'checksum mismatch' }

        # ACT
        $actualError = { Invoke-Staging } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be 'checksum mismatch'

        Should -Invoke Set-Content `
            -Times 0
    }
}
