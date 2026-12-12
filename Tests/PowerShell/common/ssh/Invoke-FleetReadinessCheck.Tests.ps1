BeforeAll {

    # Every collaborator has a suite of its own; stubbed here so only the
    # order of the steps and the exit code are under test.
    function Read-VmProvisionerConfig { param($SecretSuffix) }
    function Invoke-VmFleetPowerOn { param($VmDefs) }
    function Write-FleetPowerOnReport { param($PowerOn) }
    function Write-FleetReadinessReport { param($VmReadiness) }

    function Resolve-FleetReadiness {
        param(
            $VmDefs,
            $FailedPowerOnNames,
            $TimeoutMinutes)
    }

    function Test-FleetRouterRelay {
        param(
            $VmReadiness,
            $HasRoutedEnvironment)
    }

    . "$PSScriptRoot\..\..\..\..\hyper-v\ubuntu\PowerShell\common\ssh\Invoke-FleetReadinessCheck.ps1"

    function New-FleetReadiness {
        param([bool[]] $AreReady)

        [PSCustomObject] @{
            VmReadiness = @($AreReady |
                ForEach-Object {
                    [PSCustomObject] @{
                        IsReady = $_
                    }
                })
            HasRoutedEnvironment = $true
        }
    }
}

Describe 'Invoke-FleetReadinessCheck' {

    BeforeEach {

        $script:stepsInOrder = [System.Collections.Generic.List[string]]::new()

        Mock Read-VmProvisionerConfig {

            $script:stepsInOrder.Add('config')

            , @([PSCustomObject] @{
                    vmName = 'router-prod' })
        }

        Mock Invoke-VmFleetPowerOn {

            $script:stepsInOrder.Add('power-on')

            [PSCustomObject] @{
                Transitions = @()
                Failed = @([PSCustomObject] @{
                        VmName = 'wl-a'
                        Reason = 'boom' })
            }
        }

        Mock Write-FleetPowerOnReport { $script:stepsInOrder.Add('power-on report') }

        Mock Resolve-FleetReadiness {

            $script:stepsInOrder.Add('readiness')

            New-FleetReadiness -AreReady @($true, $true)
        }

        Mock Test-FleetRouterRelay {

            $script:stepsInOrder.Add('relay')

            $true
        }

        Mock Write-FleetReadinessReport { $script:stepsInOrder.Add('readiness report') }
    }

    # The power-on report comes first: it is what an operator checks when the
    # wait times out. The relay is checked after the routers are up.
    It 'reads the config, powers on, waits, checks the relay, then reports' {

        # ARRANGE
        $expectedStepsInOrder = @(
            'config'
            'power-on'
            'power-on report'
            'readiness'
            'relay'
            'readiness report')

        # ACT
        Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        $script:stepsInOrder | Should -Be $expectedStepsInOrder
    }

    It 'reads the config the suffix names' {

        # ACT
        Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        Should -Invoke Read-VmProvisionerConfig `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                $SecretSuffix -eq 'Production'
            }
    }

    It 'hands the VMs that failed to power on to the readiness wait, with a 5-minute budget' {

        # ACT
        Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        Should -Invoke Resolve-FleetReadiness `
            -Times 1 `
            -Exactly `
            -ParameterFilter {
                @($FailedPowerOnNames).Count -eq 1 `
                    -and $FailedPowerOnNames[0] -eq 'wl-a' `
                    -and $VmDefs[0].vmName -eq 'router-prod' `
                    -and $TimeoutMinutes -eq 5
            }
    }

    It 'returns 0 when every VM is ready and the relay works' {

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        $actualExitCode | Should -Be 0
    }

    It 'returns 1 when a VM is not ready' {

        # ARRANGE
        Mock Resolve-FleetReadiness { New-FleetReadiness -AreReady @($true, $false) }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        $actualExitCode | Should -Be 1
    }

    # The callers this serves reach the VMs through the relay,
    # so a fleet that is all up behind a broken relay is not ready for them.
    It 'returns 1 when every VM is ready but the relay is broken' {

        # ARRANGE
        Mock Test-FleetRouterRelay { $false }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        $actualExitCode | Should -Be 1
    }

    It 'returns 0 for an empty fleet' {

        # ARRANGE
        Mock Resolve-FleetReadiness { New-FleetReadiness -AreReady @() }

        # ACT
        $actualExitCode = Invoke-FleetReadinessCheck -SecretSuffix 'Production'

        # ASSERT
        $actualExitCode | Should -Be 0
    }

    It 'touches no VM when the config cannot be read' {

        # ARRANGE
        Mock Read-VmProvisionerConfig { throw "Vault 'VmProvisioner' not found." }

        # ACT
        $actualError = { Invoke-FleetReadinessCheck -SecretSuffix 'Production' } |
            Should -Throw -PassThru

        # ASSERT
        $actualError.Exception.Message |
            Should -Be "Vault 'VmProvisioner' not found."

        Should -Invoke Invoke-VmFleetPowerOn `
            -Times 0
    }

    # The script does `exit (Invoke-FleetReadinessCheck ...)`:
    # anything else on the output stream would break that.
    It 'returns the exit code alone' {

        # ACT
        $actualOutput = @(Invoke-FleetReadinessCheck -SecretSuffix 'Production')

        # ASSERT
        $actualOutput.Count | Should -Be 1
        $actualOutput[0] | Should -BeOfType [int]
    }
}
