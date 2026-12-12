<#
.SYNOPSIS
    Structural wiring checks for provision.ps1.

.DESCRIPTION
    provision.ps1 has top-level side effects (vault read, module imports) so
    it cannot be dot-sourced safely from a test. These tests parse the file
    and check how its phases are wired: what each is handed, in what order
    they run, and which run for new VMs only.

    What each phase does is covered beside the function it calls,
    such as up\network\Invoke-HostNetworkSetup.Tests.ps1.
#>

BeforeAll {

    $script:provisionPath = Join-Path `
        $PSScriptRoot `
        '..\..\hyper-v\ubuntu\PowerShell\provision.ps1'

    $tokens = $null
    $parseErrs = $null

    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:provisionPath,
        [ref] $tokens,
        [ref] $parseErrs)

    if ($parseErrs.Count -gt 0) {
        throw "provision.ps1 has parse errors: $($parseErrs -join '; ')"
    }

    # Pull every command invocation in the file once so each test can filter
    # cheaply by command name.
    $script:commands = $script:ast.FindAll({
        param($node)

        $node -is [System.Management.Automation.Language.CommandAst]
    }, $true)

    # Returns the name of the variable that the foreach enclosing the first
    # CommandAst for $CommandName iterates over, e.g. 'newVms' or
    # 'vmsToProcess'. Used by the destructive-vs-additive loop-target
    # assertions below.
    #
    # AST shape: foreach ($vm in $newVms) { ... Invoke-Foo ... }
    #   ForEachStatementAst.Variable  -> $vm   (per-iteration variable)
    #   ForEachStatementAst.Condition -> $newVms (iterated expression)
    function Get-LoopVarFor {
        param([string] $CommandName)

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq $CommandName } |
            Select-Object -First 1

        if ($null -eq $call) {
            throw "No CommandAst found for '$CommandName' in provision.ps1."
        }

        $node = $call.Parent

        while ($null -ne $node `
                -and -not ($node -is [System.Management.Automation.Language.ForEachStatementAst])) {

            $node = $node.Parent
        }

        if ($null -eq $node) {
            throw "Call to '$CommandName' is not inside a foreach loop."
        }

        # ForEachStatementAst.Condition is a PipelineAst, even when the
        # iterated expression is a bare $var. Drill down through
        #   PipelineAst -> PipelineElements[0] (CommandExpressionAst)
        #     -> Expression (VariableExpressionAst)
        # and accept only that shape so the test stays precise.
        $expr = $node.Condition

        if ($expr -is [System.Management.Automation.Language.PipelineAst] `
                -and $expr.PipelineElements.Count -eq 1 `
                -and $expr.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst]) {

            $expr = $expr.PipelineElements[0].Expression
        }

        if ($expr -isnot [System.Management.Automation.Language.VariableExpressionAst]) {

            throw (
                "foreach for '$CommandName' iterates a non-variable " +
                "expression: $($node.Condition.Extent.Text)"
            )
        }

        return $expr.VariablePath.UserPath
    }

    # Returns the name of the variable the first call to $CommandName hands
    # its -$ParameterName, such as 'newVms' for `-NewVms $newVms`.
    # The phases that take a whole list are pinned to the right one by this.
    function Get-ArgumentVariableFor {
        param(
            [string] $CommandName,
            [string] $ParameterName)

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq $CommandName } |
            Select-Object -First 1

        if ($null -eq $call) {
            throw "No CommandAst found for '$CommandName' in provision.ps1."
        }

        $elements = $call.CommandElements

        for ($index = 0;
                $index -lt $elements.Count - 1;
                $index++) {

            $isNamedParameter = $elements[$index] -is [System.Management.Automation.Language.CommandParameterAst] `
                -and $elements[$index].ParameterName -eq $ParameterName

            if ($isNamedParameter `
                    -and $elements[$index + 1] -is [System.Management.Automation.Language.VariableExpressionAst]) {

                return $elements[$index + 1].VariablePath.UserPath
            }
        }

        throw "'$CommandName' is not handed a variable as -$ParameterName."
    }
}

Describe 'provision.ps1 - bootstrap wiring (Read-VmProvisionerConfig)' {

    # The vault read / SecretManagement bootstrap was extracted to
    # common/config/Read-VmProvisionerConfig.ps1. These tests pin the
    # delegation so a future change cannot silently reintroduce the inline
    # vault-handling code (which would split error wording across two
    # places and break the helper's test coverage).

    It 'dot-sources Read-VmProvisionerConfig.ps1' {

        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match 'Read-VmProvisionerConfig\.ps1'
    }

    It 'invokes Read-VmProvisionerConfig exactly once' {

        $calls = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Read-VmProvisionerConfig' }

        @($calls).Count | Should -Be 1
    }

    It 'does not call Get-SecretVault directly (helper owns it)' {

        $calls = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Get-SecretVault' }

        @($calls).Count | Should -Be 0 `
            -Because 'vault discovery moved into Read-VmProvisionerConfig'
    }

    It 'does not call Get-Secret directly (helper owns it)' {

        $calls = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Get-Secret' }

        @($calls).Count | Should -Be 0 `
            -Because 'secret retrieval moved into Read-VmProvisionerConfig'
    }

    # The mandatory -SecretSuffix added in commit 0874c5d gives each
    # lifecycle its own VmProvisionerConfig-<Suffix> entry. A regression
    # that drops the forwarding (or substitutes a literal) would silently
    # route every invocation at the same vault key, defeating the
    # isolation. These two AST checks pin the contract end-to-end:
    # script accepts the param, and forwards the same variable through
    # to the helper.

    It 'declares -SecretSuffix as a mandatory script parameter' {

        $param = $script:ast.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'SecretSuffix' } |
            Select-Object -First 1

        $param | Should -Not -BeNullOrEmpty `
            -Because 'provision.ps1 must surface SecretSuffix to the operator'

        $hasMandatory = $param.Attributes |
            Where-Object {
                $_.TypeName.Name -eq 'Parameter' `
                    -and ($_.NamedArguments |
                        Where-Object { $_.ArgumentName -eq 'Mandatory' })
            }

        $hasMandatory | Should -Not -BeNullOrEmpty `
            -Because 'SecretSuffix must be mandatory so the caller cannot fall through to a default'
    }

    It 'forwards the script-level $SecretSuffix to Read-VmProvisionerConfig' {

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Read-VmProvisionerConfig' } |
            Select-Object -First 1

        # Walk the CommandElements in pairs looking for a
        #   -SecretSuffix $SecretSuffix
        # neighbour. CommandElements[0] is the command name, elements
        # alternate between CommandParameterAst (-Name) and the value
        # expression that follows.
        $forwarded = $false

        for ($i = 1; $i -lt $call.CommandElements.Count - 1; $i++) {

            $cur = $call.CommandElements[$i]
            $next = $call.CommandElements[$i + 1]

            if ($cur -is [System.Management.Automation.Language.CommandParameterAst] `
                    -and $cur.ParameterName -eq 'SecretSuffix' `
                    -and $next -is [System.Management.Automation.Language.VariableExpressionAst] `
                    -and $next.VariablePath.UserPath -eq 'SecretSuffix') {

                $forwarded = $true
                break
            }
        }

        $forwarded | Should -BeTrue `
            -Because 'a regression that hard-codes the suffix would silently collide lifecycles'
    }
}

Describe 'provision.ps1 - acquisition wiring (Step 4)' {

    It 'dot-sources Invoke-VmAcquisitions.ps1' {

        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match 'Invoke-VmAcquisitions\.ps1'
    }

    It 'dot-sources Invoke-JdkAcquisition.ps1 (consumed by Invoke-VmAcquisitions)' {

        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match 'Invoke-JdkAcquisition\.ps1'
    }

    It 'dot-sources Resolve-AdoptiumRelease.ps1 before Invoke-JdkAcquisition.ps1' {

        # Resolver must be loaded first because Invoke-JdkAcquisition.ps1
        # references Resolve-AdoptiumRelease at call time.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $resolverAt = $text.IndexOf('Resolve-AdoptiumRelease.ps1')
        $acqAt = $text.IndexOf('Invoke-JdkAcquisition.ps1')

        $resolverAt | Should -BeGreaterThan -1
        $acqAt | Should -BeGreaterThan -1
        $resolverAt | Should -BeLessThan $acqAt
    }

    It 'dot-sources the per-software acquirers before the orchestrator' {

        # Orchestrator references the acquirer functions at call time;
        # loading them after would still work, but loading them before is
        # the convention this repo follows (matches the post side).
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $orchAt = $text.IndexOf('Invoke-VmAcquisitions.ps1')
        $jdkAt = $text.IndexOf('Invoke-JdkAcquisition.ps1')

        $jdkAt | Should -BeLessThan $orchAt
    }

    It 'invokes Invoke-VmAcquisitions exactly once' {

        $calls = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmAcquisitions' }

        @($calls).Count | Should -Be 1
    }

    It 'calls Invoke-VmAcquisitions unconditionally (no per-field guard at orchestrator)' {

        # Field guards live INSIDE Invoke-VmAcquisitions so the orchestrator
        # does not need to know which acquirers each VM enables. This test
        # asserts the call is NOT inside an if-statement. Mirrors the
        # post-provisioning wiring shape.
        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmAcquisitions' } |
            Select-Object -First 1

        $ifAst = $call.Parent

        while ($null -ne $ifAst `
                -and -not ($ifAst -is [System.Management.Automation.Language.IfStatementAst])) {

            $ifAst = $ifAst.Parent
        }

        $ifAst | Should -BeNullOrEmpty `
            -Because 'Invoke-VmAcquisitions must be called for every VM; it self-skips when no opt-in fields are set'
    }

    It 'places Invoke-VmAcquisitions after disk acquisition and before seed-ISO generation' {

        # Ordering matters: vhdPath is created by Invoke-DiskImageAcquisition,
        # and the seed-ISO generator consumes _jdkTarballPath produced by
        # the JDK acquirer dispatched inside Invoke-VmAcquisitions.
        $byName = @{}

        foreach ($cmd in $script:commands) {

            $name = $cmd.GetCommandName()
            if ($name -in `
                    'Invoke-DiskImageAcquisition',
                    'Invoke-VmAcquisitions',
                    'Invoke-FleetSeedIsoGeneration') {

                if (-not $byName.ContainsKey($name)) {
                    $byName[$name] = $cmd.Extent.StartOffset
                }
            }
        }

        $byName['Invoke-DiskImageAcquisition'] |
            Should -BeLessThan $byName['Invoke-VmAcquisitions']

        $byName['Invoke-VmAcquisitions'] |
            Should -BeLessThan $byName['Invoke-FleetSeedIsoGeneration']
    }
}

Describe 'provision.ps1 - post-provisioning wiring (Step 5)' {

    It 'dot-sources Invoke-VmPostProvisioning.ps1' {

        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match 'Invoke-VmPostProvisioning\.ps1'
    }

    It 'dot-sources Get-JdkProvider before the orchestrator' {

        # Get-JdkProvider composes the four JdkProvider.* operations into
        # the IToolchainProvider object Get-Providers hands the
        # reconciler. Orchestrator references step functions at call
        # time; loading them after the orchestrator would still work,
        # but loading them before is the convention this repo follows.
        # Copy-VmFiles is NOT dot-sourced - it lives in
        # Infrastructure.HyperV and is imported by Install-ModuleDependencies.ps1.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $orchAt = $text.IndexOf('Invoke-VmPostProvisioning.ps1')
        $stepAt = $text.IndexOf('Get-JdkProvider.ps1')

        $stepAt | Should -BeGreaterThan -1
        $stepAt | Should -BeLessThan $orchAt
    }

    It 'does not dot-source Install-Jdk or Uninstall-Jdk scripts' {

        # Regression guard: the reconciler owns the JDK lifecycle; a
        # dot-source of these names would shadow the manifest-driven path.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Not -Match 'Install-Jdk\.ps1'
        $text | Should -Not -Match 'Uninstall-Jdk\.ps1'
    }

    It 'invokes Invoke-VmPostProvisioning exactly once' {

        $calls = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmPostProvisioning' }

        @($calls).Count | Should -Be 1
    }

    It 'calls Invoke-VmPostProvisioning unconditionally (no per-field guard at orchestrator)' {

        # Field guards live INSIDE Invoke-VmPostProvisioning so the
        # orchestrator does not need to know which steps each VM enables.
        # This test asserts the call is NOT inside an if-statement.
        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmPostProvisioning' } |
            Select-Object -First 1

        $ifAst = $call.Parent

        while ($null -ne $ifAst `
                -and -not ($ifAst -is [System.Management.Automation.Language.IfStatementAst])) {

            $ifAst = $ifAst.Parent
        }

        $ifAst | Should -BeNullOrEmpty `
            -Because 'Invoke-VmPostProvisioning must be called for every VM; it self-skips when no opt-in fields are set'
    }

    It 'places Invoke-VmPostProvisioning after Invoke-FleetVmCreation' {

        # Post-provisioning needs a running, SSH-reachable VM, which
        # Invoke-FleetVmCreation guarantees by blocking until SSH is up.
        $byName = @{}

        foreach ($cmd in $script:commands) {

            $name = $cmd.GetCommandName()
            if ($name -in 'Invoke-FleetVmCreation', 'Invoke-VmPostProvisioning') {
                if (-not $byName.ContainsKey($name)) {
                    $byName[$name] = $cmd.Extent.StartOffset
                }
            }
        }

        $byName['Invoke-FleetVmCreation'] |
            Should -BeLessThan $byName['Invoke-VmPostProvisioning']
    }
}

Describe 'provision.ps1 - engine selection (-SkipToolchains / -SkipFiles / -SkipEnvVars)' {

    It 'declares a -SkipToolchains switch parameter' {

        # The engine is selected by a visible, per-invocation parameter (set by
        # the (Ansible) menu scenario), not an ambient env var.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match '\[switch\]\s*\$SkipToolchains'
    }

    It 'threads -SkipToolchains into Invoke-VmPostProvisioning' {

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmPostProvisioning' } |
            Select-Object -First 1

        $call.Extent.Text | Should -Match 'SkipToolchains'
    }

    It 'declares a -SkipFiles switch parameter' {

        # Peer of -SkipToolchains for the second pair of engines: the file
        # engine is selected by the same visible, per-invocation parameter
        # mechanism, not an ambient env var.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match '\[switch\]\s*\$SkipFiles'
    }

    It 'threads -SkipFiles into Invoke-VmPostProvisioning' {

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmPostProvisioning' } |
            Select-Object -First 1

        $call.Extent.Text | Should -Match 'SkipFiles'
    }

    It 'declares a -SkipEnvVars switch parameter' {

        # Peer of the two above for the third pair of engines. Without it the
        # Ansible env flow can only ever re-reconcile a block the in-line
        # transport already wrote, so nothing would ever observe that engine
        # authoring one.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Match '\[switch\]\s*\$SkipEnvVars'
    }

    It 'threads -SkipEnvVars into Invoke-VmPostProvisioning' {

        $call = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-VmPostProvisioning' } |
            Select-Object -First 1

        $call.Extent.Text | Should -Match 'SkipEnvVars'
    }

    It 'does not orchestrate the Ansible flow from PowerShell' {

        # The Ansible toolchain path is a separate operator command
        # (provision-toolchains.sh), run by the (Ansible) scenario - not shelled
        # out from here. So provision.ps1 references neither the removed engine
        # resolver nor an Ansible shell-out helper.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Not -Match 'Get-ToolchainEngine'
        $text | Should -Not -Match 'Invoke-AnsibleToolchainProvisioning'
    }
}

Describe 'provision.ps1 - host network setup wiring' {

    # Invoke-HostNetworkSetup stamps each workload's router as _RouterVm,
    # which every later phase reaches the workload through.
    # Its own suite covers that; these cases pin where provision.ps1 calls it.

    It 'runs Invoke-HostNetworkSetup inside the Host network setup phase' {

        # ARRANGE
        $setupCall = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-HostNetworkSetup' } |
            Select-Object -First 1

        # ACT
        $actualPhaseCall = $setupCall.Parent

        while ($null -ne $actualPhaseCall `
                -and -not ($actualPhaseCall -is [System.Management.Automation.Language.CommandAst] `
                    -and $actualPhaseCall.GetCommandName() -eq 'Invoke-WithPhaseTimer')) {

            $actualPhaseCall = $actualPhaseCall.Parent
        }

        # ASSERT
        $actualPhaseCall.Extent.Text | Should -BeLike "*-Name 'Host network setup'*"
    }

    It 'hands it every VM to process, with the internet-route override' {

        # ARRANGE
        $setupCall = $script:commands |
            Where-Object { $_.GetCommandName() -eq 'Invoke-HostNetworkSetup' } |
            Select-Object -First 1

        # ACT
        $actualVariableName = Get-ArgumentVariableFor `
            -CommandName 'Invoke-HostNetworkSetup' `
            -ParameterName 'VmDefs'

        # ASSERT
        $actualVariableName |
            Should -Be 'vmsToProcess'

        $setupCall.Extent.Text |
            Should -BeLike '*-AllowInternetRouteFault:$AllowInternetRouteFault*'
    }

    It 'sets up the host network before any disk work' {

        # ARRANGE
        $offsetByName = @{}

        foreach ($command in $script:commands) {

            $name = $command.GetCommandName()

            if ($name -in 'Invoke-HostNetworkSetup', 'Invoke-DiskImageAcquisition' `
                    -and -not $offsetByName.ContainsKey($name)) {

                $offsetByName[$name] = $command.Extent.StartOffset
            }
        }

        # ACT / ASSERT
        $offsetByName['Invoke-HostNetworkSetup'] |
            Should -BeLessThan $offsetByName['Invoke-DiskImageAcquisition']
    }
}

Describe 'provision.ps1 - new-vs-existing pipeline split' {

    # Pins each per-VM foreach to the right list variable so a regression
    # that swaps a destructive step onto $vmsToProcess (re-creating
    # existing VMs - data loss) or an additive step onto $newVms (silently
    # not reconciling existing VMs - the gap this whole refactor closes)
    # fails the suite.

    Context 'destructive steps must iterate $newVms' {

        It 'Invoke-DiskImageAcquisition iterates $newVms' {
            Get-LoopVarFor 'Invoke-DiskImageAcquisition' | Should -Be 'newVms'
        }

        It 'Invoke-FleetSeedIsoGeneration is handed $newVms' {

            # ACT
            $actualVariableName = Get-ArgumentVariableFor `
                -CommandName 'Invoke-FleetSeedIsoGeneration' `
                -ParameterName 'NewVms'

            # ASSERT
            $actualVariableName | Should -Be 'newVms'
        }

        It 'Invoke-FleetVmCreation is handed $newVms' {

            # ACT
            $actualVariableName = Get-ArgumentVariableFor `
                -CommandName 'Invoke-FleetVmCreation' `
                -ParameterName 'NewVms'

            # ASSERT
            $actualVariableName | Should -Be 'newVms'
        }
    }

    Context 'additive steps must iterate $vmsToProcess' {

        It 'Invoke-VmAcquisitions iterates $vmsToProcess' {
            Get-LoopVarFor 'Invoke-VmAcquisitions' | Should -Be 'vmsToProcess'
        }

        It 'Invoke-VmPostProvisioning iterates $vmsToProcess' {
            Get-LoopVarFor 'Invoke-VmPostProvisioning' | Should -Be 'vmsToProcess'
        }
    }
}

Describe 'provision.ps1 - cross-process timing export (feature 88 D1-B / D2-B)' {

    # provision.ps1 shells out to nothing here; it is instead the CHILD half of
    # the process-boundary timing bridge - a parent orchestrator sets
    # $env:TIMING_TREE_OUTPUT_PATH and provision.ps1 serialises its phase tree
    # there. D2-B collapsed the hand-written `if ($env:...) { Export-PhaseTimingTree
    # ... }` guard at each site to a single self-guarding
    # Export-PhaseTimingTreeIfRequested call: the env-var name and the guard now
    # live once inside the Common.PowerShell shim, whose behaviour (writes when
    # the var is set, no-ops when unset or the context was never initialised) is
    # owned by that module's Export-PhaseTimingTreeIfRequested.Tests.ps1.
    # provision.ps1 has top-level side effects (vault read, module imports) so it
    # cannot be dot-sourced to exercise it end-to-end; these AST checks therefore
    # pin what provision.ps1 owns - the two unguarded call sites - the same
    # structural way the rest of this suite pins wiring.

    BeforeAll {

        $script:exportCalls = @($script:commands |
            Where-Object { $_.GetCommandName() -eq 'Export-PhaseTimingTreeIfRequested' })

        # The outer try/finally (the one with a Finally block); the inner
        # Wsl2NotReady try has a catch but no finally. Its Finally offsets
        # bound the finally-path export; anything before them is the
        # early-exit-path export.
        $script:outerTry = $script:ast.FindAll({
            param($node)

            $node -is [System.Management.Automation.Language.TryStatementAst] `
                -and $null -ne $node.Finally
        }, $true) |
            Select-Object -First 1
    }

    It 'invokes Export-PhaseTimingTreeIfRequested exactly twice (finally + reboot-exit)' {

        # exit 0 in the Wsl2NotReady branch bypasses the finally, so each path
        # must emit its own export - one call would silently drop the partial
        # reboot-required run's timings.
        $script:exportCalls.Count | Should -Be 2
    }

    It 'no longer calls the pre-D2-B guarded Export-PhaseTimingTree directly' {

        # Regression guard for a partial revert: the raw export verb belongs
        # behind the self-guarding shim now, so a bare call here would mean the
        # hand-written env guard crept back in.
        $raw = @($script:commands |
            Where-Object { $_.GetCommandName() -eq 'Export-PhaseTimingTree' })

        $raw.Count | Should -Be 0
    }

    It 'no longer hand-writes the TIMING_TREE_OUTPUT_PATH env guard' {

        # The env-var name is single-sourced inside the shim now; a lingering
        # `if ($env:TIMING_TREE_OUTPUT_PATH)` (or a -Path binding of it) would
        # mean a site was left un-collapsed.
        $text = Get-Content `
            -Path $script:provisionPath `
            -Raw

        $text | Should -Not -Match 'env:TIMING_TREE_OUTPUT_PATH' `
            -Because 'D2-B moved the guard and the contract name into the Common.PowerShell shim'
    }

    It 'calls the shim unguarded (no -Path argument)' {

        # The shim owns the destination via its env-var read; a -Path here would
        # reintroduce the per-site contract knowledge D2-B removed.
        foreach ($call in $script:exportCalls) {
            $call.Extent.Text | Should -Not -Match '-Path'
        }
    }

    It 'exports from the outer try/finally (fires on success and failure)' {

        $script:outerTry | Should -Not -BeNullOrEmpty

        $finallyExtent = $script:outerTry.Finally.Extent

        $inFinally = @($script:exportCalls |
            Where-Object {
                $_.Extent.StartOffset -ge $finallyExtent.StartOffset `
                    -and $_.Extent.EndOffset -le $finallyExtent.EndOffset
            })

        $inFinally.Count | Should -Be 1 `
            -Because 'the finally export covers both the normal-completion and thrown-failure paths'
    }

    It 'exports on the Wsl2NotReady early-exit path, before the finally' {

        # The reboot-required branch calls exit 0, so it exports before the
        # finally it will never reach.
        $finallyStart = $script:outerTry.Finally.Extent.StartOffset

        $earlyExport = @($script:exportCalls |
            Where-Object { $_.Extent.StartOffset -lt $finallyStart })

        $earlyExport.Count | Should -Be 1 `
            -Because 'a partial reboot-required run must still hand off its timings despite exiting early'
    }
}
