BeforeAll {

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\Ansible\ops\staging\Save-VerifiedArtifact.ps1"

    $script:destination = 'C:\staging\OpenJDK21U.tar.gz'
    $script:lockPath = 'C:\staging\OpenJDK21U.tar.gz.lock.json'

    function Invoke-SaveVerifiedArtifact {

        Save-VerifiedArtifact `
            -Url 'https://example.invalid/OpenJDK21U.tar.gz' `
            -Destination $script:destination `
            -ExpectedHashHex 'EXPECTEDHASH' `
            -Algorithm 'SHA256' `
            -ResolvedVersion '21.0.5+11'
    }

    function New-FileHashResult {
        param($Hash)

        [PSCustomObject] @{
            Hash = $Hash
        }
    }
}

Describe 'Save-VerifiedArtifact' {

    BeforeEach {

        # Nothing staged, and a download that hashes as upstream said it would.
        Mock Test-Path { $false }
        Mock Get-FileHash { New-FileHashResult -Hash 'EXPECTEDHASH' }
        Mock Invoke-WebRequest { }
        Mock Remove-Item { }
        Mock Set-Content { }
    }

    It 'downloads the artifact to its destination when nothing is staged' {

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Invoke-WebRequest `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $Uri -eq 'https://example.invalid/OpenJDK21U.tar.gz' `
                    -and $OutFile -eq $script:destination
            }
    }

    It 'hashes the download with the algorithm upstream published' {

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Get-FileHash `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $LiteralPath -eq $script:destination `
                    -and $Algorithm -eq 'SHA256'
            }
    }

    It 'pins the version, checksum and source beside a verified download' {

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $LiteralPath -eq $script:lockPath `
                    -and "$Value" -like '*"resolvedVersion": "21.0.5+11"*' `
                    -and "$Value" -like '*"checksum": "EXPECTEDHASH"*' `
                    -and "$Value" -like '*"algorithm": "SHA256"*' `
                    -and "$Value" -like '*"sourceUrl": "https://example.invalid/OpenJDK21U.tar.gz"*'
            }
    }

    It 'takes a hash that differs from upstream''s only in letter case' {

        # ARRANGE
        Mock Get-FileHash { New-FileHashResult -Hash 'expectedhash' }

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Remove-Item `
            -Times 0

        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly
    }

    # The roles pull by name and check nothing, so this is the only gate:
    # a tampered download left in place would be served to the VMs.
    It 'removes the download, pins nothing and throws when the hash is wrong' {

        # ARRANGE
        $expectedMessage =
            "Stage-ToolchainArtifacts: checksum mismatch for '$script:destination'. " +
            "Upstream advertised 'EXPECTEDHASH' but the download from " +
            "'https://example.invalid/OpenJDK21U.tar.gz' hashed to 'TAMPEREDHASH'. Nothing staged."

        Mock Get-FileHash { New-FileHashResult -Hash 'TAMPEREDHASH' }

        # ACT
        $actualError = { Invoke-SaveVerifiedArtifact } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be $expectedMessage

        Should -Invoke Remove-Item `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $LiteralPath -eq $script:destination
            }

        Should -Invoke Set-Content `
            -Times 0
    }

    It 'reuses a staged copy whose bytes still match its pin' {

        # ARRANGE
        Mock Test-Path { $true }

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Invoke-WebRequest `
            -Times 0

        Should -Invoke Set-Content `
            -Times 0
    }

    # A pin beside bytes that no longer match it proves nothing about them.
    It 'downloads again when a staged copy no longer matches its pin' {

        # ARRANGE
        Mock Test-Path { $true }

        # Stale on the cache check, sound once it has been fetched again.
        $script:hashReads = 0

        Mock Get-FileHash {

            $script:hashReads++

            $script:hashReads -eq 1 `
                ? (New-FileHashResult -Hash 'STALEHASH') `
                : (New-FileHashResult -Hash 'EXPECTEDHASH')
        }

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Invoke-WebRequest `
            -Times 1 `
            -Exactly

        Should -Invoke Set-Content `
            -Times 1 `
            -Exactly
    }

    # A pin with no artifact beside it is left over from an interrupted run.
    It 'downloads when only the pin is on disk' {

        # ARRANGE
        Mock Test-Path { $LiteralPath -eq $script:lockPath }

        # ACT
        Invoke-SaveVerifiedArtifact

        # ASSERT
        Should -Invoke Invoke-WebRequest `
            -Times 1 `
            -Exactly
    }
}
