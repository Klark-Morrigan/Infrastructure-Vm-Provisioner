BeforeAll {

    function ConvertFrom-NugetHashBase64 { param($Base64) }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging\Resolve-NugetPackageHash.ps1"

    $script:registrationUrl =
        'https://api.nuget.org/v3/registration5-semver1/some.tool/1.2.3.json'

    $script:catalogUrl = 'https://catalog.example/some.tool.1.2.3.json'

    function New-CatalogEntry {
        param(
            $PackageHash,
            $PackageHashAlgorithm)

        $entry = [ordered] @{}

        if ($PackageHash) {
            $entry.packageHash = $PackageHash
        }

        if ($PackageHashAlgorithm) {
            $entry.packageHashAlgorithm = $PackageHashAlgorithm
        }

        [PSCustomObject] $entry
    }
}

Describe 'Resolve-NugetPackageHash' {

    BeforeEach {

        Mock ConvertFrom-NugetHashBase64 { 'ABCDEF0123' }

        Mock Invoke-RestMethod {
            [PSCustomObject] @{
                catalogEntry = $script:catalogUrl } } `
            -ParameterFilter {
                $Uri -eq $script:registrationUrl
            }

        Mock Invoke-RestMethod {
            New-CatalogEntry `
                -PackageHash 'q83vASM=' `
                -PackageHashAlgorithm 'SHA512' } `
            -ParameterFilter {
                $Uri -eq $script:catalogUrl
            }
    }

    It 'returns the hash as hex beside the package download URL' {

        # ARRANGE
        $expectedHashHex = 'ABCDEF0123'
        $expectedSourceUrl = 'https://www.nuget.org/api/v2/package/Some.Tool/1.2.3'

        # ACT
        $actualPackage = Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3'

        # ASSERT
        $actualPackage.HashHex | Should -Be $expectedHashHex
        $actualPackage.SourceUrl | Should -Be $expectedSourceUrl
    }

    # The registration index is keyed by the lower-cased ID.
    # Asked with the ID as typed, it answers 404 for any ID holding a capital.
    It 'asks the registration index for the lower-cased ID' {

        # ACT
        Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3'

        # ASSERT
        Should -Invoke Invoke-RestMethod `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Uri -eq $script:registrationUrl
            }
    }

    It 'converts the catalog''s base64 hash' {

        # ARRANGE
        $expectedBase64 = 'q83vASM='

        # ACT
        Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3'

        # ASSERT
        Should -Invoke ConvertFrom-NugetHashBase64 `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Base64 -eq $expectedBase64
            }
    }

    It 'takes the algorithm name in any case' {

        # ARRANGE
        Mock Invoke-RestMethod {
            New-CatalogEntry `
                -PackageHash 'q83vASM=' `
                -PackageHashAlgorithm 'sha512' } `
            -ParameterFilter {
                $Uri -eq $script:catalogUrl
            }

        # ACT
        $actualPackage = Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3'

        # ASSERT
        $actualPackage.HashHex | Should -Be 'ABCDEF0123'
    }

    # Without a catalog entry there is no hash to pin,
    # and a package staged unpinned would reach the VM unverified.
    It 'refuses a registration that names no catalog entry' {

        # ARRANGE
        $expectedMessage =
            "Stage-ToolchainArtifacts: registration for 'Some.Tool@1.2.3' at " +
            "'$script:registrationUrl' has no catalogEntry URL; cannot pin a hash."

        Mock Invoke-RestMethod {
            [PSCustomObject] @{
                id = 'Some.Tool' } } `
            -ParameterFilter {
                $Uri -eq $script:registrationUrl
            }

        # ACT
        $actualError = { Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message | Should -Be $expectedMessage
    }

    It 'refuses a catalog entry with no <Missing>' -ForEach @(
        @{
            Missing = 'hash'
            PackageHash = $null
            PackageHashAlgorithm = 'SHA512'
        }
        @{
            Missing = 'hash algorithm'
            PackageHash = 'q83vASM='
            PackageHashAlgorithm = $null
        }
    ) {

        # ARRANGE
        $expectedMessage =
            "Stage-ToolchainArtifacts: catalog entry for 'Some.Tool@1.2.3' at " +
            "'$script:catalogUrl' is missing packageHash / packageHashAlgorithm."

        Mock Invoke-RestMethod {
            New-CatalogEntry `
                -PackageHash $PackageHash `
                -PackageHashAlgorithm $PackageHashAlgorithm } `
            -ParameterFilter {
                $Uri -eq $script:catalogUrl
            }

        # ACT
        $actualError = { Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be $expectedMessage

        Should -Invoke ConvertFrom-NugetHashBase64 `
            -Times 0
    }

    # The download is verified as SHA-512.
    # A hash of another kind would never match and would read as tampering.
    It 'refuses a hash algorithm other than SHA512' {

        # ARRANGE
        $expectedMessage =
            "Stage-ToolchainArtifacts: 'Some.Tool@1.2.3' advertises hash " +
            "algorithm 'SHA256'; only SHA512 is supported."

        Mock Invoke-RestMethod {
            New-CatalogEntry `
                -PackageHash 'q83vASM=' `
                -PackageHashAlgorithm 'SHA256' } `
            -ParameterFilter {
                $Uri -eq $script:catalogUrl
            }

        # ACT
        $actualError = { Resolve-NugetPackageHash `
            -Id 'Some.Tool' `
            -Version '1.2.3' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message | Should -Be $expectedMessage
    }
}
