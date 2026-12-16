# Infrastructure-VM-Provisioner

> Reusable Windows scripting tooling for automated Hyper-V VM provisioning and removal.

## Index

- [Overview](#overview)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Networking](#networking)
- [setup-secrets.ps1](#setup-secretsps1)
  - [Optional: install a JDK](#optional-install-a-jdk)
  - [Removing a JDK](#removing-a-jdk)
  - [JDK list shape (multiple entries)](#jdk-list-shape-multiple-entries)
  - [Optional: install a .NET SDK](#optional-install-a-net-sdk)
  - [Optional: install .NET global tools](#optional-install-net-global-tools)
  - [Optional: install PowerShell](#optional-install-powershell)
  - [Optional: copy files to the VM](#optional-copy-files-to-the-vm)
    - [Bulk entries](#bulk-entries)
  - [Optional: set system-wide environment variables](#optional-set-system-wide-environment-variables)
  - [Router VM (kind: router)](#router-vm-kind-router)
- [provision.ps1](#provisionps1)
  - [Phase-timing report and cross-process export](#phase-timing-report-and-cross-process-export)
- [Test-HostNetworkPreflight.ps1](#test-hostnetworkpreflightps1)
- [Test-RouterAccess.ps1](#test-routeraccessps1)
- [Update-RouterFirewall.ps1](#update-routerfirewallps1)
- [Get-VmRuntimeDiag.ps1](#get-vmruntimediagps1)
- [start-vms.ps1](#start-vmsps1)
- [ensure-vms-ready.ps1](#ensure-vms-readyps1)
- [set-env-vars.ps1](#set-env-varsps1)
- [deprovision.ps1](#deprovisionps1)
- [Toolchain provisioning via Ansible (Common-Ansible)](#toolchain-provisioning-via-ansible-common-ansible)
  - [Toolchain engine (selecting the live path)](#toolchain-engine-selecting-the-live-path)
  - [Consuming Common-Ansible](#consuming-common-ansible)
  - [Acquire, verify, stage (the integrity gate)](#acquire-verify-stage-the-integrity-gate)
  - [The toolchains taxonomy block (sections 2 and 3)](#the-toolchains-taxonomy-block-sections-2-and-3)
  - [Running the flow](#running-the-flow)
  - [Reading the run report](#reading-the-run-report)
    - [What is installed (toolchain_report)](#what-is-installed-toolchain_report)
    - [What it came from (artifact_report)](#what-it-came-from-artifact_report)
- [File provisioning via Ansible (Common-Ansible)](#file-provisioning-via-ansible-common-ansible)
  - [File transport (the two chains)](#file-transport-the-two-chains)
  - [Controller-side path translation](#controller-side-path-translation)
  - [The playbook](#the-playbook)
  - [Reading the files report](#reading-the-files-report)
- [Environment variable provisioning via Ansible (Common-Ansible)](#environment-variable-provisioning-via-ansible-common-ansible)
  - [Which engine runs](#which-engine-runs)
  - [The playbook and its one owned rule](#the-playbook-and-its-one-owned-rule)
  - [Reading the environment variables report](#reading-the-environment-variables-report)
- [CI](#ci)
- [Repo structure](#repo-structure)

---

## Overview

General-purpose, reusable Windows scripting tooling for automated Hyper-V VM
provisioning. Not specific to any single project - intended to be consumed by
other projects that need self-hosted infrastructure.

Automates creation and removal of Hyper-V VMs on Windows 11, with Ubuntu
installed and a default user configured via cloud-init. All parameters are
stored in an AES-256 encrypted local vault scoped to the Windows user account;
nothing sensitive is committed to the repo.

---

## Requirements

PowerShell 7+ (`pwsh`). Windows PowerShell 5.1 is not supported.

---

## Quick start

**Prerequisites:** Windows 11 with Hyper-V enabled, PowerShell 7+, and
Administrator privileges. WSL2 is installed automatically by `provision.ps1`
on first run if not already present (a reboot may be required).
`Common.PowerShell` and `Infrastructure.Secrets` are installed from
PSGallery automatically on first run.

```powershell
# 1. Store config in the local vault (once per machine)
.\hyper-v\ubuntu\shared\setup-secrets.ps1 -ConfigFile C:\private\vm-config.json

# 2. Provision VMs (run as Administrator)
.\hyper-v\ubuntu\PowerShell\provision.ps1 -SecretSuffix Production

# 3. Bring VMs back up after a reboot (run as Administrator)
.\hyper-v\ubuntu\PowerShell\start-vms.ps1 -SecretSuffix Production

# 4. Bring the fleet back to ready after a host reboot (run as Administrator)
.\hyper-v\ubuntu\PowerShell\ensure-vms-ready.ps1 -SecretSuffix Production

# 5. Re-apply the declared envVars block without a full provision (as Administrator)
.\hyper-v\ubuntu\PowerShell\set-env-vars.ps1 -SecretSuffix Production

# 6. Remove VMs when no longer needed (run as Administrator)
.\hyper-v\ubuntu\PowerShell\deprovision.ps1 -SecretSuffix Production
```

---

## Networking

VMs are organised into **environments**. An environment is one Hyper-V
Private switch (`privateSwitchName`) plus exactly one router VM whose
private NIC carries the environment's gateway IP. Every workload VM in
the environment attaches its only NIC to the same Private switch and
routes its egress through the router VM. Multiple environments can
coexist on one host - each owns an independent subnet and an
independent router VM that MASQUERADEs out the host's shared External
switch.

```mermaid
flowchart LR
  subgraph Host[Hyper-V host]
    direction LR
    EXT[External vSwitch<br/>host-bridged]
    subgraph PROD[Production environment]
      direction LR
      PR[Router VM<br/>prod]
      P1[Workload VM] & P2[Workload VM]
      PSW[Private vSwitch<br/>prod]
      PR --- PSW
      PSW --- P1
      PSW --- P2
    end
    subgraph E2E[E2E environment]
      direction LR
      ER[Router VM<br/>e2e]
      E1[Workload VM] & E2[Workload VM]
      ESW[Private vSwitch<br/>e2e]
      ER --- ESW
      ESW --- E1
      ESW --- E2
    end
    PR --- EXT
    ER --- EXT
  end
  EXT --- LAN[(Upstream LAN / internet)]
```

The host itself is not the gateway anymore. `provision.ps1` no longer
creates a singleton Internal switch, no longer assigns a host vNIC IP,
and no longer registers a `New-NetNat` rule. The host's only role in
the data plane is the External switch the router VMs share. See the
[problem statement](docs/dev/implementation/53%20-%20nat%20router%20vm/problem.md)
for why this matters (Windows allows only one `New-NetNat` to carry
real egress, and production owns that slot).

**Per-environment invariants** (preflight enforces every one):

- Every VM in the JSON declares `privateSwitchName`. VMs sharing a
  value are in the same environment.
- Every environment with workload VMs has **exactly one** router VM in
  the JSON. A router-only batch is allowed (bootstrap path); a
  workload-only batch is rejected.
- Within an environment, all VMs share the same `gateway` and
  `subnetMask`. The workloads' `gateway` equals the router VM's
  `privateIpAddress`.

**Migration from the legacy singleton-NAT topology.** Hosts originally
provisioned under the pre-feature-53 layout had a `VmLAN` Internal
switch with `VmLAN-NAT` registered against it. Both `provision.ps1`
(via `Invoke-NetworkSetup`) and `deprovision.ps1` (via
`Invoke-NetworkTeardown`) idempotently clean up that state: any
`New-NetNat` whose prefix covers an environment's gateway IP is
removed, and any host vNIC carrying the gateway IP is unassigned. The
legacy `VmLAN` switch itself is not torn down by either flow - it is
free to remove with `Remove-VMSwitch VmLAN -Force` once no VMs are
attached.

---

## setup-secrets.ps1

Run once per machine before `provision.ps1`.

```powershell
# Recommended: read config from a file outside the repo
.\hyper-v\ubuntu\shared\setup-secrets.ps1 -ConfigFile C:\private\vm-config.json

# Optional: require a vault-level password on top of Windows user scope
.\hyper-v\ubuntu\shared\setup-secrets.ps1 -ConfigFile C:\private\vm-config.json -RequireVaultPassword
```

Installs `Microsoft.PowerShell.SecretManagement` and
`Microsoft.PowerShell.SecretStore` if missing, registers the `VmProvisioner`
vault, validates the JSON, and stores it as the `VmProvisionerConfig` secret.
Re-running safely updates the stored config.

**Config file format** - a JSON array, one object per VM:

```jsonc
[
  {
    "vmName":            "ubuntu-01-ci",
    "cpuCount":          2,
    "ramGB":             4,
    "diskGB":            40,
    "ubuntuVersion":     "24.04",
    "username":          "u-01-admin",
    "password":          "...",
    "ipAddress":         "192.168.1.101",
    "subnetMask":        "24",
    "gateway":           "10.10.0.1",
    "dns":               "8.8.8.8",
    "vmConfigPath":      "E:\\a_VMs\\Hyper-V\\Config",
    "vhdPath":           "E:\\a_VMs\\Hyper-V\\Disks",
    "privateSwitchName": "PrivateSwitch-Production"
  },
  {
    "vmName":             "router-prod",
    "cpuCount":           1,
    "ramGB":              1,
    "diskGB":             20,
    "ubuntuVersion":      "24.04",
    "username":           "routeradmin",
    "password":           "...",
    "subnetMask":         "24",
    "dns":                "8.8.8.8",
    "vmConfigPath":       "E:\\a_VMs\\Hyper-V\\Config",
    "vhdPath":            "E:\\a_VMs\\Hyper-V\\Disks",
    "privateSwitchName":  "PrivateSwitch-Production",
    "kind":               "router",
    "externalSwitchName":  "ExternalSwitch-Shared",
    "externalAdapterName": "Ethernet",
    "privateIpAddress":    "10.10.0.1"
  }
]
```

A workload VM's `gateway` must equal **its environment's router VM's**
`privateIpAddress` - the workload's egress traffic flows through that
router. The two VMs sit on the same `privateSwitchName`. See
[Networking](#networking) for the full topology and
[Router VM](#router-vm-kind-router) for the router-specific fields.

Router VMs default to a static upstream (`externalDhcp: false`), so
they require `ipAddress` / `gateway` like workloads. Static is the
default because the only validated host topology - Internal + ICS -
keeps a fixed `192.168.137.0/24` subnet across Wi-Fi roams, so a
pinned ext0 is stable while ICS's own DHCP allocator drifts. Workload
VMs always require both fields because their gateway is a config-time
choice (see the table below).

> **Status - DHCP mode is unfinished.** `externalDhcp: true` (the
> bridged-External path) exists in the schema but has **never worked
> end-to-end** and has no E2E coverage - the bridged-Wi-Fi switch it
> targets never reached its upstream gateway (duplicate-IP via shared
> MAC). The config validator **rejects** `externalDhcp: true` outright,
> so it cannot enter the secret JSON or be provisioned. Use the static
> default. See `Assert-RouterVmField`'s `externalDhcp` note for the
> full status.

After first boot, connect via `ssh username@ipAddress`.

| Field           | Type   | Description                                        |
|-----------------|--------|----------------------------------------------------|
| `vmName`        | string | Name in Hyper-V and as the VM's hostname           |
| `cpuCount`      | int    | Number of virtual processors                       |
| `ramGB`         | int    | RAM in GB (static allocation)                      |
| `diskGB`        | int    | OS disk size in GB                                 |
| `ubuntuVersion` | string | Ubuntu release, e.g. `"24.04"`                     |
| `username`      | string | OS user created by cloud-init on first boot. Must NOT be a stock Ubuntu system-group name (e.g. `admin`, `users`, `staff`): `useradd` would collide with the existing group and leave the VM with no login. Validated at config-load. |
| `password`      | string | Password for that user (plain text in vault only)  |
| `ipAddress`     | string | Static IPv4 address inside the VM. **Required** for workload VMs, and for router VMs (static is the only supported router mode; `externalDhcp: true`, which would DHCP-discover the IP instead, is rejected by the validator - see `externalDhcp`). |
| `subnetMask`    | string | CIDR prefix length, e.g. `"24"`. Required on every VM - workloads use it for their NIC; router VMs use it for the priv0 (downstream) NIC even under DHCP. |
| `gateway`       | string | Default gateway for the VM. **Required** for workload VMs (and **must equal** the matching router VM's `privateIpAddress` - preflight enforced). For router VMs, required in the default static mode (`externalDhcp: false`). |
| `dns`           | string | DNS server IP. On workloads this is the resolver (set to the router VM's `privateIpAddress`); on routers this is netplan's nameserver AND dnsmasq's upstream forwarder. **Topology note:** when the host is on Internal+ICS, set router `dns` to the **ICS gateway** (typically `192.168.137.1`), NOT a public resolver like `8.8.8.8` - ICS NAT for outbound UDP/53 to public IPs is unreliable, whereas the ICS gateway's built-in DNS proxy is a local hop. |
| `vmConfigPath`  | string | Windows path where seed ISO is written             |
| `vhdPath`       | string | Windows path where VHDX files are stored           |
| `privateSwitchName`  | string  | Per-environment Hyper-V Private switch this VM attaches to. Required on both VM kinds (workloads attach their only NIC to it; router VMs attach their downstream NIC to it). Created on demand by `Initialize-PrivateSwitch` when absent. |
| `kind`          | string? | Optional. `"workload"` (default) or `"router"`. See [Router VM](#router-vm-kind-router). |
| `externalSwitchName` | string | Required when `kind: router`. Host-bridged Hyper-V switch the router's upstream NIC attaches to; created on demand if absent (see `externalAdapterName`). |
| `externalAdapterName`| string | Required when `kind: router`. Physical NIC the External switch binds to when `Initialize-ExternalSwitch` needs to create it. Ignored at runtime if the switch already exists. Find the name with `Get-NetAdapter`. |
| `externalDhcp`  | bool?   | Optional, defaults to `false` (static). Addressing mode for the router VM's upstream NIC. `false` = static (requires `ipAddress` / `gateway`); `true` = DHCP from whatever LAN the host's External vSwitch is bridged to. **`true` is rejected by the config validator** (the DHCP path is unfinished) - see the Status note above and `Assert-RouterVmField`. Only meaningful when `kind: router`. |
| `privateIpAddress`   | string | Required when `kind: router`. IP the router carries on its private-side NIC; downstream VMs use it as their default gateway and DNS server. Always static - no DHCP path can pre-commit a value workloads can be configured against. |
| `javaDevKit`    | object? | Optional. Installs a JDK system-wide on first boot. Not supported on `kind: router`. See [Optional: install a JDK](#optional-install-a-jdk). |
| `dotnetSdk`     | object? | Optional. Installs a .NET SDK system-wide on first boot. See [Optional: install a .NET SDK](#optional-install-a-net-sdk). |
| `dotnetTools`   | array?  | Optional. Installs .NET global tools system-wide on first boot. Requires `dotnetSdk` on the same VM. See [Optional: install .NET global tools](#optional-install-net-global-tools). |
| `powershell`    | object? | Optional. Installs PowerShell (`pwsh`) system-wide. Read **only by the Ansible toolchain flow**, not the PowerShell reconciler. Not supported on `kind: router`. See [Optional: install PowerShell](#optional-install-powershell). |
| `files`         | array?  | Optional. Copies arbitrary host files onto the VM. See [Optional: copy files to the VM](#optional-copy-files-to-the-vm). |
| `envVars`       | object? | Optional. Writes a managed block of system-wide environment variables into `/etc/environment`. See [Optional: set system-wide environment variables](#optional-set-system-wide-environment-variables). |
| `toolchains`    | object? | Optional. Section-2/3 acquisition taxonomy block (`vmDownloaded.apt` packages, `vmDownloaded.batsLibs` bats libraries, `baseImage` daemons). Read **only by the Ansible toolchain flow**, not the PowerShell reconciler. Not supported on `kind: router`. See [The toolchains taxonomy block](#the-toolchains-taxonomy-block-sections-2-and-3). |

### Optional: install a JDK

Add a `javaDevKit` object to any VM entry to install a JDK system-wide on
first boot. When absent, no JDK is installed and the rest of provisioning is
unaffected.

```jsonc
{
  "vmName": "dev-01",
  "...":    "...",
  "javaDevKit": {
    "vendor":  "temurin",
    "version": "21"
  }
}
```

| Sub-field   | Type      | Required | Default | Allowed values                                                |
|-------------|-----------|----------|---------|---------------------------------------------------------------|
| `vendor`    | string    | yes      | -       | `temurin` (Adoptium Temurin - currently the only supported vendor). |
| `version`   | string    | yes      | -       | A **string** in one of four granularities (see below).         |

`javaDevKit` is also accepted as `null` or `[]` to **uninstall** any JDK
the reconciler previously installed - see [Removing a JDK](#removing-a-jdk) -
and as a single-element list `[{ vendor, version }]` for forward
compatibility with the multi-version shape; see
[JDK list shape](#jdk-list-shape-multiple-entries).

Version-string granularities - pick the level of pinning that suits you:

| Example         | Meaning                                          |
|-----------------|--------------------------------------------------|
| `"21"`          | Latest GA of feature release 21                  |
| `"21.0"`        | Latest GA on the 21.0 line                       |
| `"21.0.5"`      | Latest build of 21.0.5                           |
| `"21.0.5+11"`   | Exact build, no resolution                       |

`version` must be a JSON string. Numeric values like `21` are rejected so that
`"21.0"` cannot silently degrade to `21` through trailing-zero loss, and so
that `"21.0.5+11"` (not a valid JSON number) follows the same rule as the
other granularities.

At provision time the requested granularity is resolved against the
[Adoptium v3 API](https://api.adoptium.net/q/swagger-ui/) to a concrete build
(for example `"21"` -> `21.0.6+7`) along with its SHA-256 and download URL.
The resolved build is then pinned in a host-side lockfile next to the cached
tarball so subsequent provisioning runs reuse the exact same bytes - no
silent upgrades between runs.

**Cache artifacts** - written into `vhdPath` (same directory as the cached
Ubuntu VHDX):

| File                                                | Purpose                                                                 |
|-----------------------------------------------------|-------------------------------------------------------------------------|
| `jdk-{vendor}-{requestedVersion}-linux-x64.tar.gz`  | The Temurin tarball, keyed by the requested (not resolved) version.     |
| `jdk-{vendor}-{requestedVersion}-linux-x64.lock.json` | Sidecar pin recording `resolvedVersion`, `sha256`, `sourceUrl`, and download timestamp. |
| `dotnet-tool-{id}-{version}.nupkg`                  | A .NET global tool's NuGet package, prefetched once on the host so VMs never contact `nuget.org` directly. Verified against the registration-leaf SHA-512 and the nuget.org repo countersignature before being committed to the cache. |
| `dotnet-tool-{id}-{version}.lock.json`              | Sidecar pin recording `sha512`, `source` URL, and acquisition timestamp. A re-run with a matching SHA short-circuits to a cache hit without re-fetching or re-verifying. |

The cache key uses the **requested** version, so two VMs that both ask for
`"21"` share one cache slot. The lockfile is authoritative on subsequent
runs - the resolver is not re-invoked - so a `"21"` request cannot silently
upgrade to a newer build between provisionings.

To invalidate the pin:

- **Delete the lockfile** to force re-resolution against the live Adoptium
  API on the next run (use this to pull in a newer build for a coarse
  request like `"21"`).
- **Delete only the tarball** to trigger a self-heal redownload of the
  exact build the lockfile pinned to (useful when the cached file is
  corrupt but the pin is still wanted).

Neither file is committed - the cache lives entirely on the host, same
trust model as the cached Ubuntu VHDX.

**On the VM** - after the VM is up and cloud-init has finished, the
post-provisioning orchestrator pushes the cached tarball over its
already-open SSH session via the host file server (the same mechanism
`Infrastructure-GitHubRunners` uses to ship the actions-runner binary).
The reconciler's JDK provider then extracts the tarball into the
install directory via `Infrastructure.HyperV`'s `Expand-VmTarball`
primitive (atomic dir-swap, no intermediate file on the VM disk),
wires up `/usr/local/bin` symlinks for every JDK binary, and writes a
system-wide environment script:

| Location                              | Purpose                                                                          |
|---------------------------------------|----------------------------------------------------------------------------------|
| `/opt/jdk-{vendor}-{resolvedVersion}/` | Install root. Path embeds the *resolved* build so coexisting installs do not collide if the requested version is later bumped. |
| `/etc/profile.d/jdk.sh`               | Exports `JAVA_HOME` and prepends `$JAVA_HOME/bin` to `PATH`. Sourced by every login shell automatically. |

The install runs **out-of-band**, not via cloud-init `runcmd`. cloud-init's
job is to bootstrap the OS; the provisioner installs optional software.
Same pattern as the runner install in Infrastructure-GitHubRunners. This
keeps the seed ISO's lifecycle short (it carries the plaintext admin
password and is detached as soon as SSH is reachable) and avoids putting
cloud-init stage knowledge into the host provisioner.

Because the export script lives under `/etc/profile.d/`, any user account
later created on the VM - including those provisioned by
[Infrastructure-Vm-Users](https://github.com/Klark-Morrigan/Infrastructure-Vm-Users) -
sees `JAVA_HOME` and `java` on `PATH` without any additional configuration
in that repo. This is the deliberate split of responsibilities: the
provisioner owns "software the box needs"; Vm-Users owns identities.

Re-runs are idempotent through the reconciler's manifest-driven diff:
if the on-VM `javaDevKit-<resolvedVersion>.json` manifest already
records the desired version, the reconciler reports it as a no-op and
nothing on the VM is touched.

### Removing a JDK

To remove a previously installed JDK from a long-lived VM without
rebuilding it, set `javaDevKit` to `null` (or an empty array `[]`) on
the same VM entry and re-run `provision.ps1`:

```jsonc
{
  "vmName": "dev-01",
  "...":    "...",
  "javaDevKit": null
}
```

The reconciler treats absence of the field as "this VM has no opinion
about JDKs" (skip) and explicit `null` / `[]` as "ensure none
installed". On the VM, the manifest written at install time
(`/var/lib/infra-provisioner/manifests/javaDevKit-*.json`) drives the
teardown: every install dir, `/usr/local/bin` symlink, and
`/etc/profile.d/jdk.sh` recorded there is removed, then the manifest
itself last so a crash mid-uninstall leaves a recovery anchor for the
next run to replay against.

Once the JDK is gone, the cleanest follow-up is to **delete the field
entirely**. The reconciler then sees nothing to do for `javaDevKit` and
stays a clean no-op.

The host-side tarball cache under `vhdPath` is **not** touched - it is
keyed by `{vendor, requestedVersion}` and may be shared with other VMs
that still want the install.

### JDK list shape (multiple entries)

For forward compatibility with the multi-version contract the reconciler
plans to support, `javaDevKit` also accepts a list:

```jsonc
{
  "javaDevKit": [
    { "vendor": "temurin", "version": "21" }
  ]
}
```

v1 supports one JDK per VM, so the list is capped at one entry. A
longer list fails schema with the observed count. Use the list shape
only when the multi-version surface lands; the scalar form remains the
recommended way to declare a single JDK.

### Optional: install a .NET SDK

Add a `dotnetSdk` object to any VM entry to install a .NET SDK system-wide
on first boot. When absent, no .NET SDK is installed and the rest of
provisioning is unaffected. The provider is registered alongside
`javaDevKit` and shares the same reconciler lifecycle (install on first
provision, no-op on re-runs, removal via `null` / `[]`).

```jsonc
{
  "vmName": "dev-01",
  "...":    "...",
  "dotnetSdk": {
    "channel": "10.0",
    "version": "10.0.100"
  }
}
```

| Sub-field   | Type   | Required | Default | Allowed values                                          |
|-------------|--------|----------|---------|---------------------------------------------------------|
| `channel`   | string | yes      | -       | `<major>.<minor>` (e.g. `"10.0"`). Selects the release-metadata channel. |
| `version`   | string | yes      | -       | A **string** in one of three granularities (see below). |

`dotnetSdk` is also accepted as `null` or `[]` to **uninstall** any .NET
SDK the reconciler previously installed (same `null` / `[]` semantics as
`javaDevKit`) and as a single-element list `[{ channel, version }]` for
forward compatibility with the multi-version shape. v1 supports one
SDK per VM, so a longer list fails schema with the observed count.

The install extracts the tarball into `/opt/dotnet-{resolvedVersion}/`,
writes `/etc/profile.d/dotnet.sh` exporting `DOTNET_ROOT`, `PATH`, and
`DOTNET_CLI_TELEMETRY_OPTOUT=1`, and creates `/usr/local/bin/dotnet` as a
symlink to the driver so non-login shells (cron, systemd, `ssh user@host
cmd`) also resolve `dotnet`. Telemetry is opted out by default - these
VMs are unattended CI runners with no operator to consent.

Version-string granularities - pick the level of pinning that suits you:

| Example       | Meaning                                                    |
|---------------|------------------------------------------------------------|
| `"10"`        | Latest SDK on the channel (major-only)                     |
| `"10.0"`      | Latest SDK on the channel (major.minor)                    |
| `"10.0.100"`  | Exact SDK feature-band build                               |

Both `channel` and `version` must be JSON strings. Numeric values like
`10.0` are rejected so `"10.0"` cannot silently degrade to `10` through
trailing-zero loss - the same rule the `javaDevKit.version` field
enforces.

### Optional: install .NET global tools

Add a `dotnetTools` array to any VM entry to install one or more
[.NET global tools](https://learn.microsoft.com/dotnet/core/tools/global-tools)
system-wide on first boot. The field is opt-in - absent or empty arrays
leave the VM untouched - and **requires `dotnetSdk` on the same VM** (the
SDK is needed to run `dotnet tool install`). Entries install in array
order; a failure on any entry fails the provisioning, same posture as
the JDK and SDK installs.

```jsonc
{
  "vmName": "ci-runner-01",
  "...":    "...",
  "dotnetSdk":   { "channel": "10.0", "version": "10.0.100" },
  "dotnetTools": [
    { "id": "dotnet-reportgenerator-globaltool", "version": "5.4.4" }
  ]
}
```

| Sub-field | Type   | Required | Allowed values                                                                 |
|-----------|--------|----------|--------------------------------------------------------------------------------|
| `id`      | string | yes      | A NuGet package id matching `^[A-Za-z0-9._-]+$`.                               |
| `version` | string | yes      | An **exact NuGet version pin**. No `"latest"`, no floating ranges (`[1.0,2.0)`), no whitespace. Reproducibility takes priority; if a version needs to move, edit the JSON. |

Unknown sub-fields are rejected at schema time to catch silent typos
(`versoin` vs `version`), the same strict-by-design posture
`dotnetSdk` and `javaDevKit` take.

`dotnetTools` is also accepted as `null` or `[]` to **uninstall** any
.NET global tools the reconciler previously installed. `dotnetTools: []`
is allowed regardless of whether `dotnetSdk` is set - "no tools" is a
coherent state on any VM, SDK or not.

### Optional: install PowerShell

Add a `powershell` object to any VM entry to install PowerShell (`pwsh`)
system-wide from Microsoft's self-contained Linux release tarball.

```jsonc
{
  "vmName": "ci-runner-01",
  "...":    "...",
  "powershell": { "version": "7.6" }
}
```

| Sub-field | Type   | Required | Allowed values |
|-----------|--------|----------|----------------|
| `version` | string | yes      | `"7"`, `"7.6"`, or `"7.6.4"`. Must be a string - numeric JSON values are rejected, same rule and same reason as `javaDevKit.version`. Prereleases are not accepted. |

There is no `vendor` sub-field: Microsoft is the only publisher of
PowerShell, so the knob would be dead data rather than a future extension
point. Unknown sub-fields are rejected at schema time to catch silent
typos, the same strict-by-design posture the other toolchain fields take.

`powershell` is also accepted as `null` or `[]` to **uninstall** any
PowerShell the flow previously installed, and as a single-element list
`[{ version }]` for symmetry with `javaDevKit` and `dotnetSdk`. v1
installs one PowerShell per VM; a longer list is a hard error naming the
VM.

**Why a VM would want it.** The `ci-dotnet` reusable workflow's composite
actions all declare `shell: pwsh`. A self-hosted runner without the
interpreter fails at the first step that runs a shell with a bare
`pwsh: command not found` - and none of that workflow's toolchain
preflights can report anything better, because they are themselves
PowerShell and cannot run either.

**Ansible flow only.** Unlike `javaDevKit` / `dotnetSdk` / `dotnetTools`,
this field is read only by the
[Ansible toolchain flow](#toolchain-provisioning-via-ansible-common-ansible).
The PowerShell reconciler has no matching provider, so a `powershell`
entry is inert under `provision.ps1`'s built-in toolchain path. That path
is not the live one - see
[Toolchain engine](#toolchain-engine-selecting-the-live-path) - so this is
a deliberate non-duplication rather than a gap: a second implementation of
a toolchain nobody drives through the legacy engine would be dead code to
maintain.

**Loose pins resolve host-side.** `"7.6"` is resolved to a concrete
`7.6.4` by the [staging step](#acquire-verify-stage-the-integrity-gate),
which downloads that release's tarball, verifies it against the SHA-256
the release's own `hashes.sha256` manifest publishes, and stages it under
the exact name the role pulls by. The Common-Ansible `powershell` role
composes its archive name from the version and **rejects a loose pin**, so
unlike the JDK and SDK roles it does no upstream lookup of its own - the
staging step's resolution is its only input, and its only integrity gate.

**Native prerequisites are handled for you.** The tarball carries its own
.NET runtime but not the platform's ICU libraries, without which `pwsh`
will not start - and a stock Ubuntu 24.04 image has no ICU at all. The
Common-Ansible `powershell` role installs them itself, so a `powershell`
entry needs **no** companion
[`toolchains.vmDownloaded.apt`](#the-toolchains-taxonomy-block-sections-2-and-3)
line. It then runs the freshly installed `pwsh` and fails loudly if the
interpreter will not start, which turns any prerequisite the role's
package list missed - a distro bump renames it - into an actionable
provisioning error rather than an unexplained CI break days later.

### Optional: copy files to the VM

Add a `files` array to any VM entry to copy arbitrary host files onto the
VM after cloud-init finishes. Each entry is a `{ source, target }` pair -
local Windows path on the host, absolute Linux path on the VM.

```jsonc
{
  "vmName": "dev-01",
  "...":    "...",
  "files": [
    { "source": "C:\\jars\\mylib-1.0.jar", "target": "/opt/lib/mylib-1.0.jar" },
    { "source": "C:\\fixtures\\seed.json", "target": "/var/data/seed.json" }
  ]
}
```

| Sub-field | Required | Notes                                                                  |
|-----------|----------|------------------------------------------------------------------------|
| `source`  | yes      | Windows path. **Must exist at validation time** - typos fail before any VM work begins. |
| `target`  | yes      | Absolute Linux path on the VM (must start with `/`). Parent directory is created if absent. |

The copy is performed over the same SSH session and host file server used
by other post-provisioning steps (see [provision.ps1](#provisionps1) step
10). The actual file transfer is delegated to
`Infrastructure.HyperV`'s `Copy-VmFiles` cmdlet - the validator that
backs the schema (`Assert-VmFilesField`) also lives there. Both are
reused by `Infrastructure-Vm-Users` for its own (user-owned) file copies.
Re-runs overwrite the target file with the current host source -
the user's intent is "this file should look like this".

This in-line copy is one of two interchangeable transports for the same
`files` array. `provision -SkipFiles` stands it down - that run then copies
nothing, and the Ansible transport is a second command you run yourself. See
[File transport](#file-transport-the-two-chains).

**Ownership model in the provisioner**: every file copied by this step
lands `root:root, 0644`. The provisioner runs *before* user creation, so
no app users exist yet to chown to. Files needing a per-user owner belong
in `Infrastructure-Vm-Users`'s `files` array, which runs after that step
creates the users.

`files` is **purely user data** - no install step (JDK, future Maven, ...)
reads from these paths. Each install is self-contained. This keeps the
contract simple: the user owns the target paths and what lives there.

#### Bulk entries

For a directory of related files (a JAR classpath, a fixtures tree, ...),
a bulk entry copies every match of a host wildcard under one VM target
directory without enumerating each file in the config. Single and bulk
entries can be mixed freely in the same `files` array.

```jsonc
{
  "vmName": "ci-01",
  "...":    "...",
  "files": [
    { "pattern": "C:\\jars\\*.jar", "targetDir": "/opt/ci-jars" }
  ]
}
```

| Sub-field              | Required | Default | Notes                                                                                                  |
|------------------------|----------|---------|--------------------------------------------------------------------------------------------------------|
| `pattern`              | yes      | -       | Host-side wildcard accepted by `Get-ChildItem -Path`. Must match at least one file when the transport runs. |
| `targetDir`            | yes      | -       | Absolute Linux directory on the VM (must start with `/`). Created if absent.                            |
| `recurse`              | no       | `false` | Descend into subdirectories of `pattern`'s root.                                                        |
| `preserveRelativePath` | no       | `false` | Mirror the host subtree under `targetDir` instead of flattening every match to its basename. Useful for a Maven-style tree. |

`source` and `pattern` are mutually exclusive on a single entry - mixing
them is a validation error so the intent stays unambiguous. Bulk entries
land `root:root, 0644`, same as single entries, with the same ownership
rationale described above.

Each bulk entry runs as its own `Copy-VmFilesByPattern` call, dispatched
in JSON order alongside any single entries in the same array. Errors
(zero matches, target-path collisions) are reported per entry, before
any SSH I/O happens for that entry - so a misspelled pattern names
itself in the failure instead of being lost in a batched run.

The transport is delegated to `Infrastructure.HyperV`'s
[`Copy-VmFilesByPattern`](https://github.com/Klark-Morrigan/Infrastructure-HyperV/blob/master/Infrastructure.HyperV/Public/FileTransfer/Copy-VmFilesByPattern.ps1) -
see its notes for the exact wildcard semantics (including the zero-match
and target-collision pre-flight errors raised before any SSH I/O).

### Optional: set system-wide environment variables

Add an `envVars` object to any VM entry to write a sentinel-delimited
managed block of `NAME="VALUE"` lines into `/etc/environment`. Unlike
`/etc/profile.d/*.sh` snippets (sourced only by login shells), this file
is read by `pam_env` for **every** login session, interactive or not.

It is **not** read by systemd system services. `pam_env` is a PAM module,
and a systemd unit starts outside PAM entirely, so a declaration here
reaches an SSH session and misses the daemon running beside it - the two
disagree, and only one of them is what CI runs under. A service that
needs these variables has to be given them explicitly, by an
`EnvironmentFile=-/etc/environment` drop-in owned by whatever provisions
that unit.

```jsonc
{
  "vmName": "ci-01",
  "...":    "...",
  "envVars": {
    "blockName": "ci-01-app",
    "entries": [
      { "name": "FOO_HOME", "value": "/opt/foo" }
    ]
  }
}
```

| Sub-field           | Required | Notes                                                                                                                                                              |
|---------------------|----------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `blockName`         | yes      | Sentinel name for the managed block (`# BEGIN <blockName>` / `# END <blockName>`). Operator-chosen so multiple consumers (this provisioner, Vm-Users, ...) can coexist. Validated against `^[A-Za-z0-9._ -]+$`, 1-128 chars, no leading / trailing whitespace. |
| `entries`           | yes      | Array of `{ name, value }` pairs. May be empty - see the removal note below.                                                                                       |
| `entries[].name`    | yes      | POSIX identifier (`^[A-Za-z_][A-Za-z0-9_]*$`). Unique across entries.                                                                                              |
| `entries[].value`   | yes      | Non-empty, no `\n` / `\r` / `\0`. Written as `NAME="VALUE"` with `"` and `\` escaped.                                                                              |

Lines outside the managed block - Ubuntu's default `PATH=...`, any
operator additions, other consumers' blocks - are preserved
byte-for-byte across re-runs. The file's ownership and mode stay
`root:root, 0644`, the only mode `pam_env` reliably reads.

Omitting `envVars` on a subsequent run is a **no-op** - the previously
written block stays put. To remove the block explicitly, set
`entries: []` on the same VM entry and re-run `provision.ps1`; the
transport treats an empty array as "remove this managed block". Same
explicit-removal model as the JDK `uninstall` flag.

The transport is delegated to `Infrastructure.HyperV`'s
[`Set-VmEnvironmentVariables`](https://github.com/Klark-Morrigan/Infrastructure-HyperV/blob/master/Infrastructure.HyperV/Public/EnvVars/Set-VmEnvironmentVariables.ps1) -
see its notes for the exact managed-block, atomic-write, and
skip-unchanged semantics.

An Ansible engine writes the same block from the same config, and it is
the one to reach for when re-applying an edit without a full
`provision.ps1` run:
[Environment variable provisioning via Ansible](#environment-variable-provisioning-via-ansible-common-ansible).
The two are byte-compatible on the same host, and - unlike `files` and
toolchains - there is no skip switch selecting between them.

### Router VM (kind: router)

Set `"kind": "router"` on a VM entry to provision a dual-NIC Linux
gateway instead of a single-NIC workload VM. A router VM replaces the
host's single `New-NetNat` slot (Windows allows only one NetNat to
carry traffic out to the upstream LAN) with a per-environment VM that
MASQUERADEs outbound and forwards DNS, so multiple isolated
environments can each have a real egress without competing for the
host's NAT slot. Background: see
[docs/dev/implementation/53 - nat router vm/problem.md](docs/dev/implementation/53%20-%20nat%20router%20vm/problem.md).

```jsonc
{
  "vmName":             "router-prod",
  "cpuCount":           1,
  "ramGB":              1,
  "diskGB":             20,
  "ubuntuVersion":      "24.04",
  "username":           "routeradmin",
  "password":           "...",
  "ipAddress":          "192.168.137.20",
  "subnetMask":         "24",
  "gateway":            "192.168.137.1",
  "dns":                "192.168.137.1",
  "vmConfigPath":       "E:\\a_VMs\\Hyper-V\\Config",
  "vhdPath":            "E:\\a_VMs\\Hyper-V\\Disks",
  "kind":                "router",
  "externalSwitchName":  "ExternalSwitch-Shared",
  "externalAdapterName": "Ethernet",
  "privateSwitchName":   "PrivateSwitch-Production",
  "privateIpAddress":    "10.10.0.1"
}
```

The upstream NIC defaults to **static** (`externalDhcp: false`), shown
above: a fixed `ipAddress` / `gateway` on the ICS subnet and `dns`
pointing at the ICS gateway (`192.168.137.1`). This is the only
validated topology - ICS owns a fixed `192.168.137.0/24` regardless of
which Wi-Fi the host is on, so the pinned address survives roaming
while ICS's own DHCP allocator does not.

**Config contrast** - static (the default and only usable mode):
`externalDhcp` omitted or set `false`, with `ipAddress` + `gateway`
present (as in the example above). DHCP would be `externalDhcp: true`
with neither field - but that is rejected by the validator (see below).

> **DHCP mode (`externalDhcp: true`) is unfinished and unsupported.**
> It targets a bridged-Wi-Fi / Ethernet External switch (the router
> would lease an IP from the physical LAN, discovered via Hyper-V KVP
> after boot), but that path has **never worked end-to-end** - the
> bridged-Wi-Fi switch never reached its upstream gateway (duplicate-IP
> via shared MAC) - and no E2E scenario exercises it. The config
> validator **rejects `externalDhcp: true`** outright, so it cannot
> enter the secret JSON or be provisioned; the gate lifts when the path
> is validated end-to-end and covered by E2E.

`externalAdapterName` is the host's physical NIC the External switch
will bind to when `Initialize-ExternalSwitch` needs to create it. Run
`Get-NetAdapter` to see the available names on the host. If the
External switch with the configured `externalSwitchName` already
exists, this field is ignored at runtime.

**NIC layout.** Two adapters, both with statically pinned MACs so the
cloud-init netplan's match-by-MAC blocks find their NIC across reboots
and kernel-naming changes:

| Adapter            | Hyper-V switch                  | Guest name (via `set-name`) | Addresses                                                                                       | Role                                           |
|--------------------|---------------------------------|------------------------------|-------------------------------------------------------------------------------------------------|------------------------------------------------|
| `Network Adapter`  | `externalSwitchName` (existing) | `ext0`                       | Static (default): `ipAddress/subnetMask` + default via `gateway` + DNS = `dns`. DHCP (`externalDhcp: true`) is unvalidated. | Upstream egress; MASQUERADE source.            |
| `Private`          | `privateSwitchName` (created)   | `priv0`                      | `privateIpAddress/subnetMask` (always static)                                                   | Downstream gateway / DNS for environment VMs.  |

**Cloud-init payload.** The router seed ISO lands:

- `/etc/netplan/99-router.yaml` - both NICs, match-by-MAC, with
  `set-name: ext0 / priv0`.
- `/etc/sysctl.d/99-router.conf` - `net.ipv4.ip_forward = 1`.
- `/etc/nftables.conf` - `inet filter forward` chain allowing `priv0 -> ext0` (new connections) and `ext0 -> priv0` (established/related only),
  plus `ip nat postrouting` with `oifname "ext0" masquerade`.
  The `input` chain drops by default.
  On `ext0` it admits SSH and ping only from the management host (the configured `gateway`, which is the ICS host),
  because the router's sshd takes password logins and the host forwards between its Wi-Fi and this switch.
  `priv0` stays open to the workloads behind it.
  A router built from an earlier seed is brought up to date with [Update-RouterFirewall.ps1](#update-routerfirewallps1).
- `/etc/dnsmasq.d/router.conf` - dnsmasq bound to `priv0` and the
  configured `privateIpAddress`, `no-resolv`, upstream resolver =
  the VM's own `dns`.
- `packages: nftables, dnsmasq` - installed via `apt` on first boot
  (the router has real upstream egress as soon as `netplan apply`
  runs, so `apt-get update` works).
- `runcmd:` `netplan apply` -> `sysctl --system` ->
  `systemctl enable --now nftables.service` ->
  `systemctl enable --now dnsmasq.service`, with diagnostic dumps
  before and after `netplan apply` (`/etc/netplan/` listing +
  contents, `netplan get`, `networkctl`, `ip -4 addr`/`route`).
  Order matters: netplan must bind `priv0` before dnsmasq tries to
  listen on it; forwarding must be on before any packet traverses
  the FORWARD chain; the nftables ruleset must be loaded before
  dnsmasq starts serving requests.

**Idempotency.**

- The external switch is ensured (created on demand bound to
  `externalAdapterName` with `-AllowManagementOS:$true` so the host
  keeps its connection; reused if an `External`-type switch with
  that name already exists; rejected if the existing switch is
  `Internal` or `Private`).
- The private switch is ensured (created if absent, reused if a
  `Private`-type switch with that name already exists, rejected if
  the existing switch is `Internal` or `External`).
- Re-running `provision.ps1` against an already-provisioned router VM
  takes the normal "existing VM" path - no destructive re-creation.

**Restrictions.** Router VMs do not accept `javaDevKit`, `dotnetSdk`,
`dotnetTools`, or `powershell` blocks. The router is intentionally minimal - its only
software is `nftables` and `dnsmasq`. Surfacing the rejection at
schema-time keeps a stray toolchain entry from silently flowing
through reconcile and installing a JDK on the gateway.

---

## provision.ps1

Run as Administrator after `setup-secrets.ps1` has stored the config.

```powershell
.\hyper-v\ubuntu\PowerShell\provision.ps1 -SecretSuffix Production
```

| Parameter | Notes |
|---|---|
| `-SecretSuffix` | **Required.** Names the lifecycle to read - the vault key is `VmProvisionerConfig-<Suffix>`. Operators pass `Production`; ephemeral environments (parallel workflows, E2E) pass their own label. Mandatory so a caller cannot fall through to a default and collide with another lifecycle's data. |
| `-SkipToolchains` | Suppresses the in-line toolchain reconciler: this run installs nothing. See [Toolchain engine](#toolchain-engine-selecting-the-live-path). |
| `-SkipFiles` | Suppresses the in-line `files` transport: this run copies nothing. See [File transport](#file-transport-the-two-chains). |
| `-SkipEnvVars` | Suppresses the in-line `envVars` transport: this run writes no managed block, and retracts none either. See [Which engine runs](#which-engine-runs). |
| `-AllowInternetRouteFault` | Lets the host network preflight pass when its internet-route check fails: the FAIL becomes a WARN that still prints. For a false positive only. See [`Test-HostNetworkPreflight.ps1`](#test-hostnetworkpreflightps1). |

The three `-Skip*` switches are pure suppression - none hands off to the Ansible
counterpart, which is a second command you run yourself. A VM whose only
opt-in field is suppressed opens no SSH session and no file server at all.
Neither relaxes validation: a `files` entry naming a `source` that does not
exist on the host still fails the whole run up front, under `-SkipFiles` as
much as without it.

Reads `VmProvisionerConfig` from the vault and for each VM definition:

1. Validates all required fields.
2. Classifies each entry as **new** (no Hyper-V VM with this `vmName`
   exists AND the `ipAddress` is silent), **existing** (Hyper-V VM
   exists AND the `ipAddress` responds - the VM is up), or **skipped**
   (any other combination). New VMs get the full destructive pipeline;
   existing VMs are *reconciled* - only the idempotent additive steps
   (host-side acquisitions and post-provisioning) run, so adding
   `javaDevKit` / `files` / etc. to a VM definition and re-running
   `provision.ps1` pushes the change without re-creating the VM. The
   two skipped cases get a warning explaining why:
   - VM is absent but the IP responds -> static-IP conflict with an
     unknown machine.
   - VM exists but the IP does not respond -> VM is offline; start it
     and re-run.

   The steps below note which classifications they apply to.
3. **(new VMs only)** Downloads the Ubuntu cloud image (`.vhd.tar.gz`)
   from the Ubuntu CDN into `vhdPath` once per `ubuntuVersion`, converts
   it to `.vhdx`, and caches it. On first download it also patches the
   base image via WSL2 to enable the NoCloud cloud-init datasource
   (required for Hyper-V - the Azure image ships with Azure-only
   datasource config). Subsequent runs reuse the cached, patched base
   image - no re-download or re-patch.
4. **(new VMs only)** Copies the base image to a per-VM disk
   (`{vmName}.vhdx`) and resizes it to `diskGB`.
5. **(new AND existing VMs)** Runs host-side acquisitions for each VM
   via a small per-VM orchestrator (`Invoke-VmAcquisitions`). It
   dispatches one acquirer per opt-in field:
   - **`javaDevKit`** acquires the requested Temurin tarball into
     `vhdPath` (see [Optional: install a JDK](#optional-install-a-jdk)).
     Skipped when `javaDevKit` is `null` or `[]` - the reconciler's
     "ensure none installed" signal needs no tarball.
   - **`dotnetSdk`** acquires the requested .NET SDK tarball into the
     same `vhdPath` cache as JDK tarballs, using the same
     `{software}-{requestedVersion}-linux-x64.tar.gz` + sidecar
     `.lock.json` naming convention (see
     [Optional: install a .NET SDK](#optional-install-a-net-sdk)).
     Skipped when `dotnetSdk` is `null` or `[]` for the same reason.
   - **`dotnetTools`** acquires each requested .NET global tool's
     `.nupkg` from `nuget.org` into the same `vhdPath` cache
     (filenames `dotnet-tool-{id}-{version}.nupkg` and matching
     `.lock.json`). The host verifies SHA-512 and the nuget.org repo
     countersignature before committing bytes to the cache, so VMs
     never contact `nuget.org` directly. Skipped when `dotnetTools`
     is absent, `null`, or `[]`.

   Skipped silently for VMs that have no opt-in fields. Each acquirer is
   idempotent via its on-host lockfile, so a re-run against an already-
   cached artefact is cheap. New acquirers plug in as one dispatch line
   in the orchestrator, not a new step here.
6. **(new VMs only)** Generates a cloud-init seed ISO
   (`{vmName}-seed.iso`) in `vmConfigPath` containing `meta-data` and
   `user-data`. On first boot cloud-init reads the
   ISO to create the OS user, enable SSH, and apply the static IP - no
   interactive installer needed. The static IP is installed via
   `user-data` `write_files`: cloud-init drops the netplan document at
   `/etc/netplan/99-static.yaml` (mode `0600`) and a sibling
   `/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg` containing
   `network: {config: disabled}` so cloud-init's network module never
   rewrites `/etc/netplan/*.yaml` again. A `runcmd: netplan apply`
   activates the config during first boot. Netplan - not cloud-init -
   owns the on-disk file for the life of the VM, so reboots and
   cloud-init re-evaluations cannot revert the static config to DHCP.
   Router VMs (`kind: router`) take the router-seed path instead - see
   [Router VM](#router-vm-kind-router) for the dual-NIC netplan and
   the nftables / dnsmasq / sysctl payload it lands.
7. **(always)** **Host network setup.** Hoisted to fire **before**
   disk acquisition and host-side downloads so a misconfigured host
   fails in seconds instead of after minutes of wasted setup. For
   each router VM in the batch, in dependency order:
   1. **Legacy NetNat / vNIC cleanup** first, so stale state from a
      partially-migrated host cannot falsely fail the preflight's
      IP-collision check.
   2. **External + Private switch ensures** (the preflight's first
      check is "switch exists").
   3. **`Assert-HostNetworkPreflight`** - throws when any check in the
      [`Test-HostNetworkPreflight.ps1`](#test-hostnetworkpreflightps1)
      table fails; that section is the one list of them, and the manual
      entry point for the same checks. The network profile and the ICS
      DNS proxy are **auto-repaired** in the provisioner gate: the
      profile gets flipped to `Private`, and ICS sharing is toggled
      off+on via the `HNetCfg` COM API to kick a hung DNS proxy. One
      repair attempt per check; if it doesn't take, it surfaces as a
      clean FAIL with the next steps named in the error. The
      internet-route check is report-only - disconnecting a VPN is the
      operator's call - and `-AllowInternetRouteFault` downgrades it to
      a WARN.
   4. **Router-IP discovery** for existing routers
      (`Resolve-ExistingRouterIp` - looks up the IP via Hyper-V
      KVP; new-state routers get theirs at step 8's create-vm.ps1
      KVP discovery, then a follow-up portproxy pass closes the
      loop).
   5. **Localhost portproxy** `127.0.0.1:2222 -> <routerIp>:22` so
      WSL-based tools (the Ansible flow) can reach the router VM
      without crossing ICS NAT. Static routers get theirs now; DHCP
      routers get theirs at the end of step 8.
   6. **Workload `_RouterVm` stamping** so step 8's wait-for-SSH
      and step 9's post-provisioning can find the jump host.
8. **(new VMs only)** Creates each VM (Gen 2, static RAM, VHDX from
   step 5), sets Secure Boot to `MicrosoftUEFICertificateAuthority`
   (required for Ubuntu), sets `AutomaticStopAction` to `ShutDown`
   (so a host stop cold-boots the guest rather than the Hyper-V
   default of saving state - a cold boot re-runs the runner's
   enabled systemd unit so it reconnects after a host reboot,
   whereas a resumed save-state leaves the runner offline),
   attaches the seed ISO, connects to its
   `privateSwitchName` (workload VMs) or `externalSwitchName`
   (router VMs), and starts the VM. Router VMs additionally get a
   second NIC on `privateSwitchName`, and both NICs are pinned to
   deterministic MACs that match the seed's netplan blocks. Polls
   port 22 until cloud-init finishes, then detaches and deletes the
   seed ISO. On wait-for-SSH timeout (and on router-side
   reachability-gate timeout for workloads behind a router VM), a
   host-side + best-effort guest-side runtime snapshot is captured
   to `runtime-diag.log` next to `console.log` so a failed run
   leaves forensic data without operator intervention. See
   [`Get-VmRuntimeDiag.ps1`](#get-vmruntimediagps1) for the manual
   entry point and the on-disk layout under
   `<vhdPath>/diagnostics/<vmName>/<timestamp>/`.
9. **(new AND existing VMs)** Runs post-provisioning. Opens one host file server and
    one SSH session per VM, **waits for cloud-init to finish** by
    polling `cloud-init status` every 5s and streaming a dot per
    poll (line wraps every 60 dots = 5 min) so a slow first-boot
    looks like progress, not a hang. Wall-clock cap is 600s. When
    cloud-init terminates with **non-zero exit** (its way of
    reporting a `runcmd` / `write_files` / `packages` failure), the
    provisioner **throws fatally** with a message pointing at the
    `<vhdPath>/diagnostics/<vmName>/<timestamp>/` folder where
    `Invoke-CloudInitDiagnostics` already dropped
    `cloud-init-output.log` + `cloud-init.log` + the network
    snapshot, so the underlying failure is one Read away. Then
    dispatches each enabled step:
    - **`files`** copies host files to declared VM paths (each entry is
      dispatched in JSON order: single entries via `Copy-VmFiles`, bulk
      entries via `Copy-VmFilesByPattern`; see
      [Optional: copy files to the VM](#optional-copy-files-to-the-vm)).
      Suppressed by `-SkipFiles`, which copies nothing and leaves the
      entries to the Ansible transport if you go on to run it - see
      [File transport](#file-transport-the-two-chains).
    - **`javaDevKit`** is now reconciler-owned (see the Reconciler
      subsection below) - the JDK provider extracts the prefetched
      Temurin tarball into `/opt/jdk-{vendor}-{resolvedVersion}/`,
      writes `/etc/profile.d/jdk.sh`, wires `/usr/local/bin` symlinks
      for every JDK binary, and records all owned paths in a sidecar
      manifest (see [Optional: install a JDK](#optional-install-a-jdk)).
      Setting the field to `null` or `[]` drives the manifest-based
      removal - see [Removing a JDK](#removing-a-jdk).
    - **`envVars`** writes a sentinel-delimited managed block of
      `NAME="VALUE"` lines into `/etc/environment` via
      `Set-VmEnvironmentVariables` (see
      [Optional: set system-wide environment variables](#optional-set-system-wide-environment-variables)).
      Dispatched after `files` and `javaDevKit` so a value pointing at
      content one of the earlier steps placed is referencing something
      that already exists when the file is rewritten.

    Each step is self-contained - no step consumes files left by another
    step. Adding a new step (e.g. Maven) is a one-function addition with
    one dispatch line in `Invoke-VmPostProvisioning`. Skipped silently
    for VMs that have no opt-in fields - or whose only opt-in fields are
    the ones `-SkipFiles` / `-SkipToolchains` / `-SkipEnvVars` suppressed,
    since the skip
    is decided before any transport is paid for. Idempotent on the VM side: the
    JDK install no-ops when its `release` file is already present, file
    copies overwrite with the current host source bytes, and the
    env-vars step skips the SSH write when the desired block already
    matches what is on disk.

### Reconciler

The toolchain **reconciler** is the PowerShell toolchain path that
`provision` runs in-line by default (see
[Toolchain engine](#toolchain-engine-selecting-the-live-path) for how it
is selected against the Ansible alternative). Unless `provision` is
called with `-SkipToolchains`, post-provisioning runs the reconciler in
parallel with the `files` / `javaDevKit` / `envVars` branches. For each
VM the orchestrator:

1. Calls `Initialize-VmManifestStore` once, creating
   `/var/lib/infra-provisioner/manifests/` (root:root, 0755) - the
   single source of truth for "what is installed by the reconciler
   on this VM".
2. Calls `Invoke-ToolchainReconciliation` with the array returned by
   `Get-Providers`. Each provider declares the JSON sub-field it
   owns (e.g. `javaDevKit`, `dotnetSdk`) and the four operations
   (`Get-DesiredVersions`, `Get-InstalledVersions`,
   `Install-Version`, `Uninstall-Version`); the orchestrator
   dispatches in JSON-declaration order.

Registered providers (in dispatch order):

| Provider              | JSON field    | Notes                                                                                                                                                                                                                                       |
|-----------------------|---------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `JdkProvider`         | `javaDevKit`  | Manifest-driven install/uninstall of one Temurin JDK per VM.                                                                                                                                                                                |
| `DotnetSdkProvider`   | `dotnetSdk`   | Manifest-driven install/uninstall of one .NET SDK per VM. Exports `DOTNET_ROOT`, `DOTNET_TOOLS_ROOT`, and sets `DOTNET_CLI_TELEMETRY_OPTOUT=1` via `/etc/profile.d/dotnet.sh`. `PATH` prepends both the SDK install dir and the tools dir.   |
| `DotnetToolsProvider` | `dotnetTools` | Nested under `DotnetSdkProvider`. Manifest-driven install/uninstall of one or more .NET global tools system-wide under `/usr/local/share/dotnet/tools/`, with per-command symlinks under `/usr/local/bin/`. One manifest per `(id, version)`. |

See
[docs/dev/implementation/42 - dotnet sdk/](docs/dev/implementation/42%20-%20dotnet%20sdk/)
for the full provider contract.

**Nested providers (hybrid dispatch).** A provider may declare
a `ParentProvider` field naming another provider's `Name`.
Nested providers run in the orchestrator's main loop just like
top-level providers, in `Get-Providers` array order (convention:
a parent appears before its children). The `ParentProvider`
field is pure metadata used by the children walker built into
`Invoke-ToolchainReconciliation`: before a parent provider's
`Uninstall-Version` runs, the walker reads the parent manifest's
`children` array (each entry is `{ provider, manifestPath }`)
and dispatches the matching nested provider's `Uninstall-Version`
first, so a child install that lives under the parent's install
dir is torn down before its host directory disappears. Every
other operation (install, standalone uninstall, diff/NoOp) goes
through the main loop, including for nested providers - so a
child install fires even when the parent's diff is a NoOp. A
child entry that names an unregistered provider produces a
warning and leaves the child in place rather than blocking the
parent's removal forever. The first real consumer of this
contract is `DotnetToolsProvider` (global `dotnet` nuget tools
nested under `DotnetSdkProvider`) - see
[feature 43](docs/dev/implementation/43%20-%20dotnet%20nuget/).

**Guest layout for `dotnetTools`.** Tools install system-wide
under `/usr/local/share/dotnet/tools/` (the `--tool-path` argument
to `dotnet tool install`). Each installed tool's commands are
discovered by parsing `dotnet tool list --tool-path ...` output and
surfaced as symlinks under `/usr/local/bin/{cmd}` so non-login
shells (sshd command exec, systemd units, cron) find them without
sourcing `/etc/profile.d/`. Login shells pick the same dir up
automatically because `DotnetSdkProvider`'s `/etc/profile.d/dotnet.sh`
prepends `DOTNET_TOOLS_ROOT` to `PATH`.

### Phase-timing report and cross-process export

Every `provision.ps1` run wraps its phases (host network setup, disk
acquisition, VM creation, post-provisioning, ...) in a timing framework and
prints a per-phase / per-sub-step wall-clock report at the end - on success,
on failure, and on the WSL2-reboot-required early exit. The framework is the
shared `Common.PowerShell` phase-timing surface (`Initialize-PhaseTimings`,
`Invoke-WithPhaseTimer`, `Write-PhaseTimingReport`); the console report always
prints and needs no configuration.

**Cross-process export (opt-in).** When `provision.ps1` runs as a child of a
parent orchestrator - the [Infrastructure-E2E](https://github.com/Klark-Morrigan/Infrastructure-E2E)
runner - the parent sets the `TIMING_TREE_OUTPUT_PATH` environment variable to
a file path before shelling out. On that opt-in, provision.ps1 also serialises
its phase/sub-step tree to that path (via `Export-PhaseTimingTreeIfRequested`,
the self-guarding shim that reads the variable and exports only when it is set)
so the parent can graft this run's timings under the part that shelled out,
turning an opaque "provisioning" span into its VM-boot / acquisition /
wait-for-SSH breakdown. The variable name is deliberately neutral - provision.ps1
does not know who consumes the artifact, and the guard and contract name live
once inside the shim rather than being hand-written at each export site.

- The export fires on the same success, failure, and reboot-required paths as
  the console report, so a partial run still emits what it measured.
- When `TIMING_TREE_OUTPUT_PATH` is unset (a bare operator run), nothing is
  written and behaviour is unchanged - console report only.

Requires `Common.PowerShell >= 9.3.0`, the release that added `Export-PhaseTimingTreeIfRequested`;
`Install-CommonPowerShellModule` installs at least that version.

---

## Test-HostNetworkPreflight.ps1

Run as Administrator to sanity-check the host's Hyper-V networking
before kicking off `provision.ps1`, or after any host networking
change (switch recreate, ICS toggle, Wi-Fi LAN change).

```powershell
.\hyper-v\ubuntu\PowerShell\Test-HostNetworkPreflight.ps1
```

It runs the checks `provision.ps1` runs in its `Host network preflight` phase,
as a standalone command,
so the operator can confirm a clean host without committing to a full provisioning run.
The script hands over to `Invoke-HostNetworkPreflightCheck`, which runs `Assert-HostNetworkPreflight`.

Before the checks it installs the `Infrastructure.Network.Windows` version the provisioner requires,
when the host does not have it.
A host that already has it makes no network call.

**Exit codes: three, not two**, so "the host is broken" and "I could not look" are never confused;
they call for entirely different actions:

| Code | Meaning |
|---|---|
| `0` | The host passed every check |
| `1` | The host is **faulty**: a check reported FAIL, or the relay could not be re-laid after a repair |
| `2` | The preflight **could not run**: the module could not be installed, or the preflight broke before a verdict. Says nothing about the host |

**Checks (PASS / WARN / FAIL inline):**

| # | Check | Smoking-gun failure mode it catches |
|---|---|---|
| 0 | PowerShell session is elevated | Without admin, Hyper-V and `Get-Net*` cmdlets return nothing, which every later check would misread as "switch missing". A FAIL here ends the preflight. |
| 1 | External vSwitch exists, recognized SwitchType | Switch missing, or accidentally Private (no upstream egress) |
| 2 | Host vNIC `vEthernet (<switch>)` Up + IPv4 | ICS flipped off, switch torn down without recreate |
| 3 | Switch-type-specific MAC story | **Internal**: vEthernet MAC matches a Wi-Fi NIC -> stale config (forgot to recreate as Internal after External -> ICS migration). **External**: vEthernet MAC matches a Wi-Fi NIC -> Hyper-V is MAC-translating every VM's egress to the host's Wi-Fi MAC, so the AP gives the host vNIC and every VM the same DHCP lease and they collide on the same IP. |
| 4 | Connected route to host vNIC subnet via that vNIC | Route missing -> host routes VM-subnet traffic out the Wi-Fi default gateway by mistake (the "duplicate-IP / SourceAddress=WiFi" symptom). |
| 5 | No IP collision between host vNIC and any VM on the switch | The Wi-Fi External-bridge MAC-sharing smoking gun -> host steals VM traffic via local routing. |
| 6 | vEthernet network profile = Private (Internal switches only) | `Public` blocks ICS's auto-generated DNS-In firewall rule so VM DNS queries silently drop. Auto-repaired when `-AutoRepair` is set (only toggles when current is Public; never redundantly). |
| 7 | ICS DNS proxy answers at `$DnsProbeTarget` | The proxy's known broken state: it answers UDP/53 queries with TCP RSTs. Auto-repaired via `Reset-IcsSharing` (the programmatic equivalent of toggling the WiFi Sharing checkbox), one attempt + one re-probe; failure surfaces as a clean FAIL naming the one applicable fix (start the service / repair host DNS / restart + re-toggle + reboot) followed by the commands that carry it out, one per line, ending with the re-probe. |
| 8 | Internet traffic leaves via the WAN adapter ICS shares (Internal switches only) | A VPN holds the internet route ahead of the WAN adapter. ICS NATs the VMs' traffic only out of the adapter it shares, so the VMs have no way out while the host itself stays online - and checks 1-7 all pass, the DNS probe included. Also catches ICS sharing the wrong one of two connected adapters, and a host with no internet route at all. Never auto-repaired; `-AllowInternetRouteFault` downgrades the FAIL to a WARN. |

**Parameters:**

| Param | Default | Effect |
|---|---|---|
| `-SwitchName` | `ExternalSwitch-Shared` | The External vSwitch to inspect (matches `secret.json`'s `externalSwitchName`). |
| `-DnsProbeTarget` | `192.168.137.1` | Address the DNS-via-ICS check probes (the host-side ICS gateway IP). Pass it empty to skip that check. |
| `-WanAdapterName` | the Up wireless adapter, auto-detected | WAN side: what check 8 compares the internet route against, and what `Reset-IcsSharing` toggles during auto-repair. Pass it to pin the name, such as on an Ethernet-WAN host. |
| `-AutoRepair` | off | Opt INTO check 6/7 auto-repair. Default off for the manual entry point because an interactive operator may have other VMs alive that would lose their default route during an ICS toggle. The provisioner gate calls `Assert-HostNetworkPreflight` directly with auto-repair on (no live VMs at preflight time). |
| `-RouterAddress` | `192.168.137.11` | Router VM's address on the ICS network, where the controller -> router SSH relay is re-laid after an auto-repair. Pass it empty to skip the re-lay. |
| `-AllowInternetRouteFault` | off | Downgrade check 8's FAIL to a WARN, for a host where that check is a false positive. The finding still prints. `provision.ps1` takes the same switch. |

---

## Test-RouterAccess.ps1

Check that the controller can actually reach the router VM over the host SSH relay.
It is read-only toward the host network: it changes no relay, rule or adapter.
Run it when an Ansible flow reports UNREACHABLE,
or after any host networking change (ICS toggle, switch recreate, host reboot, Wi-Fi LAN change).

```powershell
.\hyper-v\ubuntu\PowerShell\Test-RouterAccess.ps1
```

Before the check it installs the `Infrastructure.Network.Windows` version the provisioner requires,
when the host does not have it.
A host that already has it makes no network call.

**Why this exists as a separate check.** Every flow that reaches a
workload tunnels through the router as an SSH jump host, and from WSL
that hop runs over a host-side `netsh portproxy`. The host-side network
preflight checks the host's own networking - switch, vNIC, route,
profile, ICS DNS - and none of those touch that hop, so a stale relay
passes preflight as "host network preflight OK" while every controller
flow fails.
`Test-HostNetworkPreflight.ps1 -AutoRepair` re-lays the relay without looking at it first,
so this check is the one thing that reports a broken relay.

**What a failure means.** The result separates the two diagnoses:

| Stage | Meaning | Fix |
|---|---|---|
| `Connect` | Nothing listening on the port - the portproxy is absent | Re-lay the relay |
| `Banner` | Listening but not forwarding - the stale-generation signature (an ICS toggle strands iphlpsvc on the previous Internal-vSwitch network), *or* the router VM is down | Re-lay the relay; if that does not fix it, check the router is running |

Repair is `.\hyper-v\ubuntu\PowerShell\Test-HostNetworkPreflight.ps1 -AutoRepair`.

**Exit codes - three, not two**, so "the relay is broken" and "I could not
look" are never confused; they call for entirely different actions:

| Code | Meaning |
|---|---|
| `0` | Healthy |
| `1` | The relay is **broken** - the probe ran and reported a fault |
| `2` | The check **could not run** - the `Infrastructure.Network.Windows` version it needs could not be installed, or the check broke before a verdict. Says nothing about the relay |

Without the split, a failed install would report as a broken relay and
send an operator off to repair host networking that was never at fault.

**This does not gate any automated flow, on purpose.** Common-Ansible
already asserts the same hop for every Ansible flow -
`_run-playbook.sh` -> `resolve_router` ->
`ops/virtual-machines/_assert-router-reachable.sh` - and does it
WSL-side with the same `nc` + `ssh` the ProxyCommand uses, so it also
traverses the Windows Firewall that a host-side loopback probe cannot.
That is the stronger check, it already covers the users / runners /
toolchains flows alike, and nothing here duplicates it.

What it serves is the host-side cases that run **no playbook**, where
that bash probe cannot reach:

- an operator at a prompt;
- `ensure-vms-ready.ps1`, which calls the cmdlet directly. Without it
  that script could report every VM Ready - and exit 0 - while every
  flow depending on the relay was broken; and
- `Stage-ToolchainArtifacts.ps1`, as a pre-check at the very top of
  `Invoke-ToolchainStaging`.

**Why staging pre-checks it.** Nothing staging does needs the relay - it
is all host-side vault reads, upstream metadata calls, downloads and
checksums. But it is the step that runs *first*, and the bridge's assert
fires later, during dispatch. Without the pre-check a dead relay costs a
fleet's worth of upstream round trips and artifact hashing before
anything notices. The check lives there rather than in the bash wrapper
because that script is already PowerShell holding an open vault session,
so it adds no process hop and no second vault read - and it fails before
the staging directory is even created.

It is deliberately *not* fatal when it cannot run. A missing module floor
warns and proceeds, since a dependency gap is no verdict on the relay and
should not take provisioning down; an absent portproxy skips the probe
entirely, since a direct/standalone estate lays no relay. Only a probe
that ran and reported a fault stops the run.

**Scope.** The probe targets the host-side listen endpoint rather than the router's own IP, deliberately:
connecting straight to the router bypasses the relay and would report healthy while every WSL-side consumer is broken.
Being host-side loopback, the socket probe does not traverse the Windows Firewall.
So the cmdlet also reads the firewall companion rule and fails at stage `Firewall` when it is missing or disabled:
a deleted rule leaves the relay answering on the host and dead from WSL.
It proves the rule exists, not that WSL traffic passes it.

## Update-RouterFirewall.ps1

Brings a running router VM's firewall up to the ruleset the provisioner currently builds, without rebuilding the VM.

```powershell
.\hyper-v\ubuntu\PowerShell\Update-RouterFirewall.ps1 -SecretSuffix '-Production'
.\hyper-v\ubuntu\PowerShell\Update-RouterFirewall.ps1 -SecretSuffix '-E2E' -VmName router-e2e
```

**Why it exists.** A router gets its nftables ruleset from its cloud-init seed, and the seed only runs when the VM is created.
When the ruleset changes, a router that is already running keeps the old one,
and the router readiness check (`Assert-RouterReady`) then fails on it at the next provisioning run.
Its error message names this script.

**What it does**, for every router in the config, or for the one named by `-VmName`:

1. Builds the ruleset from the router's own config entry, with the same function the seed uses (`New-RouterNftablesConf`),
   so an updated router carries exactly what a rebuilt one would.
2. Stages it on the router and has `nft` check it without loading it.
3. Keeps the live file as `/etc/nftables.conf.bak`, puts the new one in place and loads it.
4. Runs `Assert-RouterReady`, the check provisioning ends with.

**What a failure leaves behind.** A ruleset the router's `nft` rejects never replaces the live file.
`nft` loads a file as one transaction, so a load that fails leaves the running rules as they were.
The first router to fail stops the run.

The session it runs over stays up while the rules change:
the ruleset accepts established connections first, and it admits SSH from the management host.

## Get-VmRuntimeDiag.ps1

Run as Administrator to capture host-side networking truth plus
(best-effort) inside-VM runtime state for a named VM, written next
to `console.log` under
`<vhdPath>/diagnostics/<vmName>/<timestamp>/runtime-diag.log`.

```powershell
.\hyper-v\ubuntu\PowerShell\Get-VmRuntimeDiag.ps1 -VmName router-e2e -SecretSuffix 'E2E'
```

Same helper (`Invoke-VmRuntimeDiag`) that fires automatically from
`create-vm.ps1`'s wait-for-SSH and router-side reachability timeout
paths - this script is the manual entry point for probing a VM
without aborting an in-flight run, or for diagnosing VMs that have
drifted IPs / lost connectivity after a successful provision.

**Captures (always; no SSH required):**

- `Get-VM` state, uptime, CPU/memory utilization
- `Get-VMNetworkAdapter` for every NIC: switch, IPs (from Hyper-V
  integration services), MAC, status
- `Get-NetIPConfiguration` for each host vEthernet the VM is
  attached to
- `Get-NetNeighbor` for every IPv4 the VM has held (catches the
  IP-drift case where Hyper-V reports one IP but the host's ARP
  cache shows another)
- `Get-NetRoute` for the /24 derived from each VM IP
- `arp -a` full dump

**Captures (best-effort; only when SSH opens within 30s):**

- `ip -4 addr show` and `ip route` (current netplan state)
- `ss -tln` (what's listening)
- `cat /etc/resolv.conf` + `resolvectl status` (DNS resolution path)
- `sudo nft list ruleset` (router NAT + filter rules)
- `journalctl -u systemd-networkd` excerpt filtered to ext0 / priv0 /
  DHCP / lease / address (catches DHCP-drift via netplan double-apply)
- `journalctl -u cloud-init` excerpt filtered to netplan / network /
  apply / reboot / error (catches cloud-init mid-run reconfigures)

SSH-open failures are logged into the same file rather than thrown,
so the host-side capture always lands.

`SecretSuffix` matches `provision.ps1` / `deprovision.ps1` -
appended to `VmProvisionerConfig` to form the vault entry name.

---

## start-vms.ps1

Run as Administrator after VMs have been created by `provision.ps1` to bring
every VM in `VmProvisionerConfig` back to `Running` after a host reboot, a
manual shutdown, or a Hyper-V "Saved" state caused by a host power event.

```powershell
.\hyper-v\ubuntu\PowerShell\start-vms.ps1
```

Reads the same `VmProvisionerConfig` from the vault and for each VM calls
`Start-VmIfStopped` from
[Infrastructure-HyperV](https://github.com/Klark-Morrigan/Infrastructure-HyperV) -
see that repo for the per-VM state-machine contract (`Off` -> Started,
`Saved` -> Resumed, `Running` -> AlreadyRunning, transient states throw).

**Idempotency** - re-running with no external state change is a true no-op:
every VM reports `AlreadyRunning`, exit code 0, no Hyper-V state change.

**Per-VM failure policy** - a single bad VM (unknown to Hyper-V, in a
transient state, etc.) does not strand the rest of the list. Each failure
is recorded and surfaced after the loop with the upstream reason; the
script exits 1 if any failure was recorded and 0 otherwise. Exit code is
the only programmatic signal - the script does not throw past the loop.

The script does **not** open an SSH session, start the host file server,
or run any post-provisioning step. "Power on" is a distinct concern from
"power on + reachable"; callers who need the latter compose `start-vms.ps1`
with their own `Wait-VmSshReady` loop. Hyper-V's native per-VM
`AutomaticStartAction` covers the auto-start-on-boot case and is
deliberately not what this script does.

---

## ensure-vms-ready.ps1

Run as Administrator to bring an already-provisioned fleet back to
**SSH-ready** after a host reboot. This is the heavier sibling of
`start-vms.ps1`: it powers every VM on (via the same power-on path) and
then waits until each one is actually reachable over SSH.

```powershell
.\hyper-v\ubuntu\PowerShell\ensure-vms-ready.ps1 -SecretSuffix Production
```

**What "ready" means** - powered on, booted, and answering an `SSH-`
banner on port 22. It is *reachability*, not a credentialed login: the
script confirms the SSH daemon is up, not that a given account can log
in. Reachability is delegated to the shared `Wait-VmSshAccessible`
helper that `provision.ps1` uses, so this script and provisioning agree
on the definition.

**Router-first ordering** - VMs are grouped by environment (one Private
switch per environment). Within each environment the **router is readied
before its workloads**: a workload sits on a private switch the host has
no route to, so it is only reachable by tunnelling through a live router
acting as its SSH jump host. A router that fails power-on or never
answers **short-circuits its workloads** - they are reported
`Unreachable (router not ready)` without a wasted tunnel attempt.
Standalone VMs (an environment with no router) are probed directly.
Environments are independent: a dead router in one does not stop another
from being readied.

**Per-VM failure policy** - one bad VM never strands the rest. Power-on
failures, router failures, and per-VM readiness timeouts are recorded and
folded into a final aggregate line
(`Ready: N, Unreachable: M, Power-on failed: K`).
The script exits 1 if any VM is not `Ready`,
or if the controller cannot reach the router over the host SSH relay
(see [Test-RouterAccess.ps1](#test-routeraccessps1)); it exits 0 otherwise.
Only a config that cannot be read stops it, before any VM is touched.
The readiness deadline is deliberately shorter than
`provision.ps1`'s first-boot budget - an existing VM is only rebooting,
not installing.

**Idempotent** - re-running against a fleet that is already up reports
every VM `Ready`, exit code 0, and changes no Hyper-V state.

Contrast with `start-vms.ps1`: that script is power-on **only** - the
lighter path for an operator about to RDP. Reach for `ensure-vms-ready.ps1`
when you (or automation) need the fleet actually reachable over SSH.

---

## set-env-vars.ps1

Run as Administrator to reconcile the operator-declared `envVars` managed
block onto an already-provisioned fleet, without a full provision.

```powershell
.\hyper-v\ubuntu\PowerShell\set-env-vars.ps1 -SecretSuffix Production

# One VM only - the counterpart of provision-env.sh's --limit
.\hyper-v\ubuntu\PowerShell\set-env-vars.ps1 -SecretSuffix Production -VmName ubuntu-02-ci
```

This is the PowerShell env engine as a standalone command, the peer of
[`ops/provision-env.sh`](#environment-variable-provisioning-via-ansible-common-ansible).
Until it existed the PowerShell engine could only be reached as a step inside
`provision.ps1`, so re-applying one edited block meant paying for a whole
provision run to reach it. It calls the same `Set-EnvironmentVariables` step
`provision.ps1` dispatches, so the two paths cannot drift.

**What it deliberately does not do** - no host-network phase (the fleet is
already up, and toggling ICS to write a text file would risk the very
connectivity the write needs), no cloud-init wait, no file server. It does keep
the router jump: a workload sits on a private switch the host has no route
into, so its session is tunnelled through its environment's router exactly as
post-provisioning tunnels its own.

**Selection** is by field presence, so a VM declaring `entries: []` is still
visited - that is the "remove the managed block" intent, not an absence. A
`-VmName` that matches nothing is an error rather than a silent no-op.

Idempotent: the transport skips the SSH write when the desired block already
matches the file, so a converged fleet reports every VM unchanged. One
unreachable VM does not strand the rest; the run exits 1 with the failures
named.

## deprovision.ps1

Run as Administrator to remove VMs that were created by `provision.ps1`.

```powershell
.\hyper-v\ubuntu\PowerShell\deprovision.ps1
```

Reads the same `VmProvisionerConfig` from the vault and for each VM definition:

1. Validates all required fields.
2. Stops the VM if running, then removes it from Hyper-V. If the VM is already
   absent (re-run after a partial failure), the Hyper-V step is skipped and
   only file cleanup is attempted.
3. Deletes the per-VM VHDX (`{vmName}.vhdx`) in `vhdPath`. If Windows VMMS
   still holds a handle after `Remove-VM`, deletion is retried up to 5 times
   with exponential backoff (capped at 30 s) via `Invoke-WithRetry` from
   `Common.PowerShell` using the file-lock retry strategy. If the file is
   still locked after all retries the script throws with the path identified;
   re-running after a few seconds retries the deletion.
4. Deletes the seed ISO (`{vmName}-seed.iso`) in `vmConfigPath` if present.
   `provision.ps1` removes it after first boot, so absence is not an error.
5. Deletes the VM configuration directory (`{vmConfigPath}/{vmName}/`) if
   present, with the same retry logic as the VHDX.

After all VMs are processed:

6. Per environment (one group per unique `privateSwitchName` in the
   config), tears down the network state owned by that environment:
   - Any `New-NetNat` rule whose prefix covers the environment's gateway
     IP is removed (idempotent legacy cleanup carried over from
     feature 53 step 2).
   - Any host vNIC carrying the gateway IP is unassigned (same legacy
     migration story).
   - The Private switch is removed **only when no VMs remain attached**.
     If VMs outside the config are still connected (e.g. provisioned by
     another lifecycle), that switch's removal is skipped and the
     other VMs keep their network.

   The environment's gateway IP is taken from the router VM's
   `privateIpAddress` when one is in the config; otherwise it falls
   back to the first workload VM's `gateway` (covers configs that
   predate the router VM but still describe the singleton-NAT
   topology).

**The base Ubuntu image is not deleted.** It is shared across all VMs of the
same Ubuntu version and is not specific to any single config entry. Delete it
manually from `vhdPath` if it is no longer needed.

---

## Toolchain provisioning via Ansible (Common-Ansible)

An Ansible-driven flow that installs toolchains onto already-provisioned VMs,
using the reusable roles that live in the
[Common-Ansible](https://github.com/Klark-Morrigan/Common-Ansible) substrate.
It spans all three sections of the acquisition taxonomy: section 1 (host-pushed
JDK / .NET SDK / .NET global tools, from the `javaDevKit` / `dotnetSdk` /
`dotnetTools` config fields documented above), section 2 (VM-downloaded apt
packages) and section 3 (the Docker daemon), the latter two from the
[`toolchains` taxonomy block](#the-toolchains-taxonomy-block-sections-2-and-3).
Every tool is installed per host. It is a **peer** to the in-repo PowerShell
[reconciler](#reconciler) - the operator picks one (see
[Toolchain engine](#toolchain-engine-selecting-the-live-path)); note the
reconciler covers section 1 only, so a VM that needs section-2/3 tools must use
the Ansible flow.
The reusable roles are substrate and stay in Common-Ansible - only the "who
gets what, on which box" wiring (the playbook, the acquire/verify/stage step,
and the operator wrappers) lives here, in the consumer that owns the estate's
egress.

### Toolchain engine (selecting the live path)

Toolchains have two interchangeable engines, selected the same way the sibling
repos (Vm-Users, GitHubRunners) select theirs - **by which chain of commands
runs**, not an ambient env var. There is no default engine baked into a flag; a
bare `provision` simply keeps its historical behaviour.

| Chain | Commands |
| --- | --- |
| PowerShell reconciler (in-line, per VM) | `provision` - installs toolchains during post-provisioning. This is what a bare `provision` does. |
| Ansible (per host) | `provision -SkipToolchains`, then `provision-toolchains.sh`. Two independent commands, run in that order. |

`-SkipToolchains` means what it says: that run installs no toolchains. It does
**not** hand off to Ansible - `provision.ps1` never invokes it - and nothing
checks that you went on to run `provision-toolchains.sh`.

Both read the same desired-state (`VmProvisionerConfig`), so the two chains are
interchangeable. The `.menu` launcher offers only the Ansible one: its Deploy
section runs `provision (skip toolchains, skip files)` before
`provision-toolchains`, and the `VM + users + runners` scenario chains them that
way. The in-line reconciler survives only as the deprecated
`provision (with in-line toolchains and files)` row in the Legacy section - a
bare `provision.ps1`, so it fires the in-line file copy with it
([File transport](#file-transport-the-two-chains)). Live correctness of either
path is verified through Infrastructure-E2E.

The flow lives under `hyper-v/ubuntu/Ansible/`:

- `playbooks/provision-toolchains.yml` - composes the substrate roles against
  every host in the fleet inventory, grouped by taxonomy section: `jdk` ->
  `dotnet_sdk` -> `dotnet_tools` -> `powershell` (section 1), `toolchain_apt` +
  `toolchain_bats_libs` (section 2), and `docker` (section 3, gated on a
  `docker` entry in the host's `baseImage`). It closes with two reporting
  roles that install nothing - `toolchain_report` and `artifact_report` - see
  [Reading the run report](#reading-the-run-report).
- `ops/provision-toolchains.sh` - the operator entry point.
- `ops/_stage-toolchain-artifacts.sh` + `ops/Stage-ToolchainArtifacts.ps1` -
  the acquire/verify/stage step (below).
- `ops/ConvertTo-PerVmToolchainConfig.ps1` - projects each VM's toolchain
  fields into a per-host map (keyed by vmName) the staging step resolves.

The host file server URL reaches the roles through the substrate bridge's
always-on inventory fragment, so this flow declares no extra vault.

### Consuming Common-Ansible

The roles are not standalone - they read the dispatch bridge's extra-vars and
inventory contract - so roles and bridge are one substrate, consumed together
from a single **sibling checkout** of Common-Ansible under the same parent
directory (`c:\a_Code\Common-Ansible`; override with `COMMON_ANSIBLE_ROOT`).
The wrapper declares this repo's needs to the consumer-agnostic bridge through
its `CA_*` contract: the `VmProvisioner` inventory vault (which also holds the
desired toolchains), the host file server, and `CA_CONSUMER_ROOT` (this repo's
`hyper-v/ubuntu/Ansible/` slice) so the bridge resolves the playbook from here
while the reusable roles resolve from the sibling.

### Acquire, verify, stage (the integrity gate)

The roles pull their tarballs / packages from the host file server by archive
name and deliberately do **not** verify a checksum at install (they trust the
file server). Integrity therefore lives in this consumer, in
`Stage-ToolchainArtifacts.ps1`, which runs before the file server starts and,
for each desired toolchain:

1. resolves the operator's loose pin (e.g. `21`) against upstream (Adoptium for
   the JDK, the .NET release feed for the SDK, NuGet for tools, the GitHub
   releases API for PowerShell) into a concrete build - reusing this repo's own
   reconciler resolvers so resolution stays one source of truth;
2. downloads the artifact from upstream and **verifies its checksum**, failing
   the whole run (nothing reaches any VM) on a mismatch;
3. stages the verified artifact under the exact archive name the role re-derives
   and pulls by; and
4. writes a per-artifact lockfile pin and a resolved-config document of the
   **concrete** versions.

The concrete versions are the pin: the `jdk` / `dotnet_sdk` roles re-resolve on
the target, so they are handed the exact resolved build (`21.0.5+11`, not `21`)
as an `--extra-vars` override, which stops the target picking a newer upstream
build than the one that was verified and staged. The `powershell` role is
stricter - it composes its archive name from the version and rejects a loose
pin outright - so there the concrete pin is not a safeguard but the only
accepted input, and this step is the only place its bytes are ever checked.

The desired toolchains are read from the per-VM `VmProvisionerConfig` secret -
the same secret the bridge reads for its inventory, so desired-state and
inventory share one source of truth. Each VM's `javaDevKit` / `dotnetSdk` /
`dotnetTools` / `powershell` fields are projected into a **per-host map** keyed
by vmName, whose values are the role-variable shape the roles consume:

```json
{
  "toolchains_resolved_by_host": {
    "ubuntu-01-ci": {
      "jdk_versions": ["21.0.5+11"],
      "dotnet_sdk_versions": [{ "channel": "10.0", "version": "10.0.100" }],
      "dotnet_tools_tools": [{ "id": "dotnet-reportgenerator-globaltool",
                               "version": "5.4.4" }],
      "powershell_versions": ["7.6.4"]
    },
    "ubuntu-02-ci": { "jdk_versions": ["17.0.13+11"] }
  }
}
```

Each host installs **only its own** toolchains: the stage step forwards this
map as one play-wide `--extra-vars` dict, and the playbook selects a host's
entry by `inventory_hostname` (the bridge keys inventory hosts by vmName). A
host absent from the map installs nothing. The stage step de-duplicates the
staged artifact set, so a build shared by several hosts is fetched and verified
once. The projection lives in `ops/ConvertTo-PerVmToolchainConfig.ps1`.

### The toolchains taxonomy block (sections 2 and 3)

Sections 2 and 3 need no host-side acquire/verify/stage -
the VM pulls apt packages from its own archive and Docker from Docker's repo -
so they bypass the staging channel entirely.
They are declared in an optional `toolchains` block on the VM's config entry,
and dispatched straight into their roles by the playbook,
which selects the block off `vm_provisioner_config` by matching `vmName` to `inventory_hostname`.
The block's outer shape (only the three known section keys, each a list) is validated by the substrate at the point it is surfaced;
each role validates its own entries.
The production `ubuntu-02-ci` runner carries exactly this block in its `VmProvisionerConfig-Production` entry,
declaring the `ci-bash` toolchain (bats and its helper libraries) plus the Docker daemon its self-hosted runner needs.
shellcheck is deliberately absent:
Common-Automation lints through its pinned `koalaman/shellcheck` image on that daemon, never a native install,
so an apt copy would only drift from the version CI checks with.

```json
"toolchains": {
  "vmDownloaded": {
    "apt": [
      { "name": "bats", "version": "1.10.0-1" },
      { "name": "zip"   },
      { "name": "unzip" }
    ],
    "batsLibs": [
      { "name": "bats-support", "version": "0.3.0" },
      { "name": "bats-assert",  "version": "2.1.0" }
    ]
  },
  "baseImage": [
    { "name": "docker" }
  ]
}
```

- `vmDownloaded` (section 2) is split by install **mechanism** into two
  sub-lists, each `{ name, version }` per entry:
  - `apt` maps 1:1 to `toolchain_apt`'s package list - distro packages
    (the bats binary, zip), the `version` an exact apt pin.
  - `batsLibs` maps 1:1 to `toolchain_bats_libs`'s library list - bats
    helper libraries fetched from GitHub tag tarballs, the `version` a tag
    without the leading `v`. apt cannot serve these; baking them here lets
    the self-hosted runner's CI user load them without the per-run sudo
    `bats-action` would otherwise need.
- `baseImage` (section 3) is a **presence gate**, not a version list: a
  `docker` entry switches on the `docker` role (a whole-daemon install), which
  installs and starts the engine.

**Docker group membership is set elsewhere.** This flow installs the daemon but
leaves `docker_group_members` empty on purpose: the runner service user
(`runnerUsername`) is owned by the GitHubRunners config, not this provisioner
secret, so GitHubRunners adds its runner user to the `docker` group in its own
flow (group membership is additive). Keeping the socket-access grant with the
repo that knows the user preserves the separation of concerns; a member of the
`docker` group is root-equivalent on the host, so that grant belongs to the
narrowest owner.

### Running the flow

Requires a WSL controller - bootstrap it with
[`ops/bootstrap-controller.sh`](hyper-v/ubuntu/Ansible/ops/bootstrap-controller.sh)
(the `bootstrap-controller (one-time)` menu entry), a thin shim that reuses the
shared Common-Ansible controller - the local `VmProvisioner` vault populated
(including each VM's toolchain fields), and the Common-Ansible sibling checkout
present.

```bash
# From hyper-v/ubuntu/Ansible/ops/, with SECRET_SUFFIX naming the lifecycle:
SECRET_SUFFIX=Production ./provision-toolchains.sh
# Forwarded args reach ansible-playbook unchanged, e.g.:
SECRET_SUFFIX=Production ./provision-toolchains.sh --limit ubuntu-02-ci --check
```

### Reading the run report

The play ends with two report blocks per host, answering different questions.
Read the first to see what the run did; read the second when something is
broken on the VM afterwards.

#### What is installed (toolchain_report)

The substrate's `toolchain_report` role names every tool it reconciled, what
happened to it, and the exact paths it owns on the VM:

```text
Toolchain report for ubuntu-02-ci -- 1 installed, 5 present, 0 removed
section 1 - host-pushed (staged on the controller, pulled from the file server)
  present   jdk 17.0.20+8
      dir   /opt/jdk-17.0.20+8
      link  /usr/local/bin/java -> /opt/jdk-17.0.20+8/bin/java
      file  /etc/profile.d/jdk.sh
  installed dotnet 10.0.100
      dir   /opt/dotnet-10.0.100
      link  /usr/local/bin/dotnet -> /opt/dotnet-10.0.100/dotnet
section 2 - vm-downloaded (the VM fetches these itself)
  present   bats 1.10.0-1
      (dpkg-managed - the package manager owns these paths)
```

Read the header first: `installed` counts what this run actually placed,
`present` what was already converged, `removed` what it tore down. A run where
everything is `present` moved no bytes - which is what the `changed=0` in the
PLAY RECAP means, and what the per-task `skipping` lines are reporting.

Symlinks are listed individually rather than counted, so the report answers
"which `java` is on PATH" directly. Section-2 apt packages and the section-3
Docker engine report no paths on purpose: dpkg, not this stack, owns their
filesystem footprint.

#### What it came from (artifact_report)

The substrate's `artifact_report` role follows, naming where each toolchain's
artifact was fetched from and whether that file - and the directory it was
unpacked into - is still on the VM:

```text
Artifact report for ubuntu-02-ci -- 0 downloaded, 0 reused from cache, 4 not needed
section 1 - host-pushed (fetched from the controller file server)
  jdk 17.0.20+8  [transfer: none]
      source    http://192.168.137.1:8080/OpenJDK17U-jdk_x64_linux_hotspot_17.0.20_8.tar.gz
      artifact  /var/cache/common-ansible/toolchains/OpenJDK17U-jdk_x64_linux_hotspot_17.0.20_8.tar.gz
                present, 195.3 MB, modified 2026-06-09 17:13
      unpacked  /opt/jdk-17.0.20+8  present
```

This is the report to open when a build fails **on** a provisioned VM rather
than during provisioning: it walks backwards from the failing binary to the
tarball it came out of. Residency is probed on every run, not inferred from
what the run did - which is exactly what makes it useful on a converged run,
where the download code never executes at all.

`transfer` records what this run did (`downloaded`, `reused-cache`, or `none`
when nothing needed installing); residency is stated separately, so
`transfer: none` next to a present artifact is the normal steady state.
`MISSING` is uppercase because it is the one word worth scanning for - an
install directory `MISSING` here while `toolchain_report` calls the tool
`present` means the manifest claims paths that are gone, and every symlink
into them dangles.

The symptom-to-diagnosis table lives in the
[role README](https://github.com/Klark-Morrigan/Common-Ansible/blob/master/roles/artifact_report/README.md).

#### Both, always

Neither report is a separate step - both are tagged `always`, so a targeted
run (`--tags jdk`) still ends with them, scoped to whatever ran.

---

## File provisioning via Ansible (Common-Ansible)

A second Ansible flow, peer to the toolchain one, carrying the
operator-declared [`files`](#optional-copy-files-to-the-vm) entries of each VM
definition to the provisioned VMs through the substrate's `vm_files` and
`files_report` roles. Same substrate, same
[sibling checkout](#consuming-common-ansible), same `VmProvisionerConfig`
desired-state - only the payload differs.

`ops/provision-files.sh` is the operator entry point. Its `CA_*` contract is
deliberately shorter than the toolchain wrapper's: the `VmProvisioner`
inventory vault and `CA_CONSUMER_ROOT`, and **no host file server**.
`ansible.builtin.copy` pushes bytes through the SSH connection the bridge has
already opened, so this flow needs no Windows-side `HttpListener` - and the
payloads never leave that channel, unlike the PowerShell engine, which
publishes every `files` entry on an unauthenticated listener on the Hyper-V
subnet for the duration of a run.

### File transport (the two chains)

Files have two interchangeable transports. Which one runs is a property of the
**chain of commands you run**, not of any one flag - `provision.ps1` never
invokes Ansible, so there is nothing for a flag to select between.

| Chain | Commands |
| --- | --- |
| PowerShell (in-line, per VM) | `provision` - copies files during post-provisioning. This is what a bare `provision` does. |
| Ansible (per host) | `provision -SkipFiles`, then `provision-files.sh`. Two independent commands, run in that order. |

`-SkipFiles` means exactly what it says: that run transports no files. It does
**not** hand off to Ansible, and nothing checks that you went on to run
`provision-files.sh` - stopping after the first command leaves the files
uncopied. The same is true of `-SkipToolchains`
([Toolchain engine](#toolchain-engine-selecting-the-live-path)) and
`-SkipEnvVars` ([Which engine runs](#which-engine-runs)); the switches are
independent, so every combination is valid, and
`provision -SkipToolchains -SkipFiles -SkipEnvVars` is the first half of the
all-Ansible chain.

A VM whose only opt-in fields are covered by the switches passed opens no SSH
session and no file server at all - the skip is decided before any transport is
paid for.

The `.menu` launcher offers only the Ansible chain here too: `provision-files`
sits between `provision (skip toolchains, skip files)` and
`provision-toolchains`, both in the Deploy section and in the
`VM + users + runners` scenario. The PowerShell transport keeps no entry of its
own - it rides the deprecated Legacy row described under
[Toolchain engine](#toolchain-engine-selecting-the-live-path).

### Controller-side path translation

`files` entries name their sources on the **Windows host that authored the
config** (`C:\jars\*.jar`), but `ansible-playbook` reads them under the **WSL
controller**, where the same file is `/mnt/c/jars/*.jar`. Nothing in the
substrate bridge translates config-supplied paths, and that is the design: the
reusable roles receive POSIX paths and stay free of drive letters, `/mnt`, and
WSL, which is what makes them testable in a plain container. Only this repo
knows the estate is Windows-hosted, so the conversion is the consumer's.

A second, easily-missed translation rides alongside it. The wrapper runs in
whatever shell launched it - Git Bash under the menu - but `ansible-playbook`
always runs under the WSL controller, because the substrate bridge re-execs
itself there and forwards its arguments **verbatim**. So the temp document the
wrapper writes needs two spellings: the local one it writes and deletes, and
the `/mnt` one the controller opens. Git Bash's `/tmp` *is* the Windows temp
directory, so nothing is relocated - only respelled.

Four pieces, all under `hyper-v/ubuntu/Ansible/ops/`:

- `_to-wsl-path.sh` - the conversion itself (`_to_wsl_path`), the inverse of
  Common-Automation's `_to_windows_path` that the pwsh.exe direction already
  uses. Drive letters translate in either case and with either slash; an
  already-POSIX or relative path passes through untouched; UNC
  (`\\server\share`) and drive-relative (`C:file`) paths are **rejected**,
  because neither has an honest `/mnt` equivalent and a guess would surface
  later as an unrecognisable "file not found". The toolchain flow's staging
  step shares it for the resolved-config path pwsh.exe hands back.
- `_resolve-vm-files-config.sh` - a pure stdin -> stdout reshape that lifts
  each VM's `files` array into one play-wide document keyed by `vmName` and
  rewrites every `source` / `pattern` on the way. `target` / `targetDir` are
  left alone: they are VM-side POSIX paths that never saw a drive letter.
  Schema validation is **not** duplicated here - the `vm_files` role owns those
  rules, so a malformed entry rides through untouched to be reported by the
  component that knows them.
  Under Git Bash `jq` is the Windows `jq.exe`,
  so the script strips the CR from every line jq writes
  and hands it translated paths only on stdin:
  Git Bash rewrites any `/`-leading argument it passes to a Windows program.
- `_create-controller-tempfile.sh` - the two-spelling handoff
  (`create_controller_tempfile` + `resolve_controller_path`). It classifies the
  shell by `uname`, the same test the bridge uses for its own re-exec, and
  converts through `cygpath -w` so it holds wherever the MSYS mount table puts
  `/tmp`. **Not** keyed on `TEMP`: MSYS rewrites that to `/tmp` on entry, so it
  reads as POSIX even under Git Bash. `_dispatch-playbook.sh` uses it too, for
  the timing callback's rows file.
- `provision-files.sh` - reads the inventory vault, pipes it through the
  reshape, and forwards the result as a single `--extra-vars` document, in the
  controller spelling. Same channel and shape the toolchain flow uses for its
  resolved pins:

```json
{
  "vm_files_by_host": {
    "ubuntu-01-ci": [
      { "source": "/mnt/c/payloads/app.jar", "target": "/opt/app/app.jar" },
      { "pattern": "/mnt/c/jars/*.jar", "targetDir": "/opt/app/lib",
        "recurse": true }
    ],
    "ubuntu-02-ci": []
  }
}
```

Every VM carrying a `vmName` appears, with an empty list when it declares no
files, so the per-host lookup never has to tell "no entry" from "nothing to
copy". A path the controller cannot reach fails the whole resolve, by name,
before any VM is touched.

### The playbook

`playbooks/provision-files.yml` composes the two substrate roles against the
bridge's `vm_provisioner_hosts` group: `vm_files` validates, resolves and
transports; `files_report` renders what it did. It is a peer of
`provision-toolchains.yml`, not a section of it - the two share a substrate, a
vault and a bridge, but either is worth running without paying for the other,
and keeping them apart is what lets the PowerShell file engine stay live
alongside this one.

Each host's desired-state is its slice of `vm_files_by_host`, selected by
`inventory_hostname` exactly as the toolchain playbook selects out of
`toolchains_resolved_by_host`. It reads that resolved dict and never
`vm_provisioner_config.files`, even though the bridge surfaces the whole config:
only the resolved copy carries the `/mnt` paths the controller can open.

The report is tagged `always`, so a `--limit` or `--tags vm_files` run still
ends with one, scoped to whatever ran. Facts are not gathered - neither role
reads one.

Prerequisites are the toolchain flow's, minus the file server:
[see above](#running-the-flow).

```bash
# From hyper-v/ubuntu/Ansible/ops/, with SECRET_SUFFIX naming the lifecycle:
SECRET_SUFFIX=Production ./provision-files.sh
# Forwarded args reach ansible-playbook unchanged, e.g.:
SECRET_SUFFIX=Production ./provision-files.sh --limit ubuntu-02-ci --check
```

### Reading the files report

The play ends with one report block per host, from the substrate's
`files_report` role. It answers the question the PLAY output cannot: a bulk
entry is one line of config that becomes an unknown number of files, and the
play names them only as loop labels interleaved with everything else.

```text
Files report for ubuntu-02-ci -- 2 copied, 4 unchanged
section 1 - named files (one declared entry, one file)
  copied    /etc/app/app.conf  root:root 0644
      source  /mnt/c/estate/config/app.conf
  unchanged /etc/app/logging.json  root:root 0644
      source  /mnt/c/estate/config/logging.json
section 2 - glob matched files (one declared entry, every file it named)
  pattern /mnt/c/estate/jars/*.jar -- 3 landed
    unchanged /opt/app/lib/engine-4.2.1.jar  root:root 0644
        source  /mnt/c/estate/jars/engine-4.2.1.jar
    unchanged /opt/app/lib/plugins-4.2.1.jar  root:root 0644
        source  /mnt/c/estate/jars/plugins-4.2.1.jar
    copied    /opt/app/lib/telemetry-1.0.0.jar  root:root 0644
        source  /mnt/c/estate/jars/telemetry-1.0.0.jar
```

The two sections read differently, which is why they are sections. A named file
is one line of config and one file, so it can be checked against the config by
eye. A matched file cannot: the pattern above it is the only thing that says
which line of config put it there, and the count beside it makes an expansion
checkable at a glance - an operator who expected four JARs and reads `3 landed`
has their answer without reading the rows.

`copied` names exactly what this run wrote, `unchanged` what was already
correct. That distinction is only available at the moment of the copy, so
re-running the flow after editing one config entry tells you precisely what
moved.

The `source` paths are the translated `/mnt/c/...` form, not the `C:\...` the
config carries - this report describes the run as the controller performed it.
See [Controller-side path translation](#controller-side-path-translation) for
why the two differ.

Unlike the toolchain reports there is no residency probe, and the omission is
deliberate: every declared file is reconciled on every run, so `copy` is
authoritative about the file it just wrote. A `stat` per file would spend a
round trip per JAR to restate what the transport already reported. If you need
to know whether a file is still on the VM some time later, that is a question
for the next run of this flow, not for this report.

---

## Environment variable provisioning via Ansible (Common-Ansible)

A third Ansible flow, peer to the file one, carrying the operator-declared
[`envVars`](#optional-set-system-wide-environment-variables) object of each VM
definition into `/etc/environment` on the provisioned VMs through the
substrate's `vm_env_vars` and `env_vars_report` roles. Same substrate, same
[sibling checkout](#consuming-common-ansible), same `VmProvisionerConfig`
desired-state - only the payload differs. The two flows are the two halves of
what an operator declared for a VM: one moves the payload, this one moves the
variables that let the VM find it.

`ops/provision-env.sh` is the operator entry point, and it is the shortest
wrapper in the repo - contract plus dispatch, nothing else:

```bash
# From hyper-v/ubuntu/Ansible/ops/, with SECRET_SUFFIX naming the lifecycle:
SECRET_SUFFIX=Production ./provision-env.sh
# Forwarded args reach ansible-playbook unchanged, e.g.:
SECRET_SUFFIX=Production ./provision-env.sh --limit ubuntu-02-ci --check
```

Operationally what that buys you is a flow with nothing to go wrong before the
dispatch: no vault read of its own, no reshape step, no temp document. It is
cheap to re-run after editing one entry, and there is no half-finished state it
can leave behind if you interrupt it. The reason it gets away with that - and
the reason the file flow cannot - is in the wrapper's own header
(`ops/provision-env.sh`), next to the code it explains.

Prerequisites are the toolchain flow's, minus the file server:
[see above](#running-the-flow). Like the file flow it declares no
`CA_NEEDS_HOST_FILE_SERVER` - there is no payload to serve at all.

### Which engine runs

Environment variables are selected the same way files and toolchains are, by a
visible per-invocation switch: `provision.ps1 -SkipEnvVars` stands the in-line
transport down, and the separate `provision-env.sh` command reconciles the
managed block instead. A bare `provision` keeps writing it during
post-provisioning exactly as before, so the switch changes nothing for an
operator who does not pass it.

The switch also hands over the **retraction** intent, not just the write: an
`entries: []` declaration means "remove the managed block", and executing that
in-line would retract a block the Ansible run is about to be asked to write.

Because the two engines write the same block rather than different artefacts,
they are usable as alternatives *and* in sequence:

| Engine | When it runs | What it is for |
| --- | --- | --- |
| PowerShell (`Set-VmEnvironmentVariables`) | in-line during any `provision` of a VM declaring `envVars` unless `-SkipEnvVars`, or on demand via [`set-env-vars.ps1`](#set-env-varsps1) | getting the block onto a VM as it is built, and re-applying it without a full provision |
| Ansible (`provision-env.sh`) | whenever you run it | re-applying after a config edit, without a full `provision`; the whole job under `-SkipEnvVars` |

Running both is safe, and by design: the two write **byte-identical** managed
blocks (`# BEGIN <blockName>` / `# END <blockName>` sentinels, `NAME="value"`
lines with `\` and `"` escaped), so each finds and replaces the other's block
rather than appending a second one. The only visible difference is position -
the PowerShell transport re-appends the block at end of file, `blockinfile`
replaces it where it stands - so a host handed back and forth just sees its
block migrate to the end once.

### The playbook and its one owned rule

`playbooks/provision-env.yml` composes the two substrate roles against the
bridge's `vm_provisioner_hosts` group: `vm_env_vars` validates, renders and
reconciles; `env_vars_report` renders what it did. Each host's desired-state is
its own config entry's `envVars` object, selected by `inventory_hostname`
exactly as `provision-toolchains.yml` selects its taxonomy block. The report is
tagged `always`, so a `--limit` or `--tags vm_env_vars` run still ends with one,
scoped to whatever ran. Facts are not gathered - neither role reads one.

The play carries exactly one rule of its own, and it is worth knowing why it is
not in the role. `Assert-VmEnvVarsField` validates the `envVars` object *whole*,
and part of what it validates is the object's own shape: a JSON object, with
sub-fields exactly `blockName` and `entries`, both required. `vm_env_vars` takes
those two as **separate vars** and never sees the wrapper, so those three rules
have no home in the role - giving them one would mean the role taking the object
instead of the two vars, forking its input contract away from `vm_files`. The
selection in the play is where the wrapper is last visible, so the check sits
immediately after it.

What it buys is a loud failure instead of a silent wrong one. `entrys` for
`entries` would otherwise select nothing, hand the role an empty entry list
beside a perfectly valid block name, and produce a run that reports success
while **retracting** the very block it was asked to write - an empty `entries`
array being the operator's explicit "remove this block" intent. The assert names
the host and the offending sub-fields; it is tagged `always` because a targeted
`--tags vm_env_vars` run is exactly when someone is iterating on this config.

A host that declares no `envVars` at all skips the rule and no-ops the role -
that is the ordinary case.

### Reading the environment variables report

The play ends with one report block per host, from the substrate's
`env_vars_report` role. It answers what the PLAY output cannot, and what `ls`
cannot either: a variable is observable only from inside a process that
inherited it.

```text
Environment variables report for ubuntu-02-ci -- 2 written, 1 unchanged
  block app-runtime -- 1 declared in /etc/environment
    unchanged APP_HOME='/opt/app'
  block ci-jars -- 2 declared in /etc/environment
    written   STARSECTOR_HOME='/opt/ci-jars/starsector'
    written   CI_JARS_OPTS='a "quoted" \ backslash'
```

Rows are grouped by managed block because that is the unit an operator acts on:
a host may carry several consumers' blocks in one file, and the block name is
what says which declaration to go and edit. Values are printed as **declared**,
in single quotes the file's own `NAME="value"` lines never use - so the escaping
is never mistaken for part of the value, and surrounding whitespace stays
visible.

`written` means this run put the block in place; `unchanged` means the host was
already carrying it. Status is a property of the **block**, not of the variable:
the block is reconciled as a unit in one atomic move, so every row of a group
carries the same value. There is no per-variable change detection to be had, and
the report does not pretend otherwise.

Full field-by-field documentation lives in the
[role README](https://github.com/Klark-Morrigan/Common-Ansible/blob/master/roles/env_vars_report/README.md).

---

## CI

CI runs on pull requests targeting `master` via `.github/workflows/ci.yml`,
which delegates to the shared reusable workflow in
[Common-PowerShell](https://github.com/Klark-Morrigan/Common-PowerShell):

```text
Klark-Morrigan/Common-PowerShell/.github/workflows/ci-powershell.yml@master
```

The shared workflow runs `scripts\Run-Tests.ps1` on PowerShell 7.
No additional CI configuration is needed in this repo.

Thin workflows lint the YAML, Bash, and Ansible surfaces by delegating to a
shared reusable workflow, so the lint config is single-sourced and cannot
drift per repo. YAML/Bash come from **Common-Automation**; the Ansible gate
comes from **Common-Ansible** (re-homed next to the controller venv that pins
its ansible-lint toolchain):

| Workflow | Delegates to | Runs |
|---|---|---|
| `.github/workflows/ci-yaml.yml` | Common-Automation | actionlint, action-validator, yamllint |
| `.github/workflows/ci-bash.yml` | Common-Automation | shellcheck, check-sh-executable, bats |
| `.github/workflows/ci-ansible.yml` | Common-Ansible | ansible-lint (composer: substrate roles on path) |

Each linter auto-skips when its surface is absent. To reproduce CI locally
(Git Bash + Docker), use the main runner. It runs the full lint suite AND the
bats tests - the local equivalent of this repo's `ci-yaml.yml` + `ci-bash.yml`:

```bash
# MAIN entry: full lint suite + bats tests (local ci-yaml.yml + ci-bash.yml).
scripts/run-ci-yaml-and-bash.sh              # or double-click scripts\run-ci-yaml-and-bash.bat
```

To run just one half:

```bash
# Lint half only: the cross-cutting linters (shellcheck, actionlint,
# action-validator, yamllint) via Common-Automation, then the composer
# ansible-lint via Common-Ansible's controller venv. Distinct from the
# Pester runner Run-Tests.ps1; runs no PowerShell tests.
scripts/run-lint-yaml-and-bash.sh            # or double-click scripts\run-lint-yaml-and-bash.bat

# Bats test half only.
scripts/run-tests-bash.sh                    # or double-click scripts\run-tests-bash.bat

# Re-stage the +x bit on tracked *.sh files (Windows checkouts drop it,
# tripping the check-sh-executable gate).
scripts/fix-permissions.sh     # or scripts\fix-permissions.bat
```

These runners delegate the cross-cutting linters and bats to Common-
Automation's engine, pointed at this repo via the
`CONSUMER_REPO_PATH` env var, so a sibling checkout at
`..\Common-Automation` is required. The lint runner additionally runs the
composer ansible-lint through `scripts/run-lint-ansible.sh`, which reuses the
shared Common-Ansible controller venv and puts the substrate roles on
`ANSIBLE_ROLES_PATH` (so `jdk` / `dotnet_sdk` / `dotnet_tools` resolve) - so a
sibling checkout at `..\Common-Ansible` with a bootstrapped `.venv` is
required for that step (it auto-skips with a `::notice::` if absent).

The bats suites under `Tests/Ansible/playbooks/` need that same shared venv,
because they run the real playbooks through `ansible-playbook` against a
fixture fleet (local connection, substrate roles stubbed) to exercise the rules
the plays own rather than delegate. They **skip** when the sibling checkout is
absent, which is what CI sees - so those cases are a local pre-push gate, not a
merge gate. Run them before pushing a playbook change.
`.gitattributes` pins `*.sh` to LF and `*.bat` to CRLF - Linux CI runners
reject CRLF shebangs.

---

## Repo structure

```text
Infrastructure-VM-Provisioner/
|- .gitattributes           # Pins *.sh to LF and *.bat to CRLF
|- .github/
|  `- workflows/
|     |- ci.yml             # Delegates to shared ci-powershell.yml in Common-PowerShell
|     |- ci-yaml.yml        # Delegates to Common-Automation reusable ci-yaml.yml
|     |- ci-bash.yml        # Delegates to Common-Automation reusable ci-bash.yml
|     `- ci-ansible.yml     # Delegates to Common-Ansible reusable ci-ansible.yml (composer)
|- hyper-v/
|  `- ubuntu/
|     |- shared/            # Slice: cross-impl vault writer both toolchains read
|     |  `- setup-secrets.ps1   # One-time vault setup
|     |- PowerShell/        # Slice: host-driven PowerShell reconciler (provision/deprovision)
|     |  |- provision.ps1       # Entry point - orchestrates all provisioning steps
|     |  |- start-vms.ps1       # Entry point - brings provisioned VMs back to Running
|     |  |- set-env-vars.ps1    # Entry point - the PowerShell env engine standalone; reconciles the declared envVars block without a full provision (peer of ops/provision-env.sh)
|     |  |- deprovision.ps1     # Entry point - reverses provision.ps1
|     |  |- Test-HostNetworkPreflight.ps1   # Manual entry point: host-side network sanity-check (Invoke-HostNetworkPreflightCheck)
|     |  |- Test-RouterAccess.ps1           # Manual entry point: can the controller reach the router over the host SSH relay (Invoke-RouterAccessCheck)
|     |  |- Update-RouterFirewall.ps1       # Manual entry point: push the current ruleset to a running router (Invoke-RouterFirewallUpdate)
|     |  |- Get-VmRuntimeDiag.ps1           # Manual entry point: host + guest runtime diag snapshot (Invoke-VmRuntimeDiag)
|     |  |- Install-ModuleDependencies.ps1  # Dot-sourced by every entry point: loads the install functions and installs every module the provisioner needs
|     |  |- common/
|     |  |  |- config/
|     |  |  |  |- ConvertFrom-VmConfigJson.ps1  # JSON parsing and validation; delegates the optional 'files' array to Infrastructure.HyperV's Assert-VmFilesField
|     |  |  |  |- Assert-JavaDevKitField.ps1    # Validates optional javaDevKit field
|     |  |  |  |- Get-NetworkModuleMinimumVersion.ps1 # The one place the lowest Infrastructure.Network.Windows version is stated; the module list and the staging relay check read it.
|     |  |  |  |- Get-SanitizedVmDisplay.ps1    # Masks password in diagnostic output
|     |  |  |  |- Group-VmsByEnvironment.ps1    # Per-environment view: groups VM defs by privateSwitchName and partitions each group into RouterVms / WorkloadVms. Single source of truth shared by preflight, provision step 7, and deprovision teardown.
|     |  |  |  `- Read-VmProvisionerConfig.ps1  # Shared bootstrap helper: vault read + schema validation, reused by provision / start-vms / deprovision
|     |  |  |- diag/
|     |  |  |  |- Get-VmDiagFolder.ps1          # Pure helper: the single source of truth for <vhdPath>/diagnostics/<vmName>/<timestamp>/ - every diag artifact (console.log, cloud-init-*.txt, ssh.log, runtime-diag.log) lands at the same path.
|     |  |  |  `- Invoke-VmRuntimeDiag.ps1      # Host-side + best-effort guest-side runtime snapshot. Auto-fires from create-vm.ps1's wait-for-SSH and router-side reachability timeout paths. Manual entry point: Get-VmRuntimeDiag.ps1.
|     |  |  |- modules/                         # Installing and loading the PowerShell modules the provisioner needs; one function per file
|     |  |  |  |- Get-LoadedModuleLabel.ps1             # A module's name and loaded version, for the line an install step logs.
|     |  |  |  |- Get-NewestInstalledModule.ps1         # The highest installed version of a module: the one an import would load.
|     |  |  |  |- Get-ProvisionerModuleRequirements.ps1 # The one list of PSGallery modules the provisioner installs, in order, each with its lowest version and why.
|     |  |  |  |- Import-ModuleInstallFunctions.ps1     # The one list of files the install needs. Dot-sourced by Install-ModuleDependencies.ps1 and the manual checks.
|     |  |  |  |- Install-CommonPowerShellModule.ps1    # Installs Common.PowerShell first, since it supplies Invoke-ModuleInstall, and leaves one version loaded.
|     |  |  |  |- Install-NetworkModuleOrWarn.ps1       # Installs the network module for a manual check; reports a failed install instead of throwing it.
|     |  |  |  |- Install-NuGetPackageProvider.ps1      # Installs the NuGet package provider when it is missing or too old.
|     |  |  |  |- Install-PowerShellCommonWithRetry.ps1 # Install-Module for Common.PowerShell with a doubling wait between attempts.
|     |  |  |  `- Install-ProvisionerModules.ps1        # Installs and loads every listed module, or only the ones an entry point names.
|     |  |  |- power/
|     |  |  |  |- Invoke-VmFleetPowerOn.ps1             # Powers every VM on, one try/catch per VM, and returns what started and what failed.
|     |  |  |  `- Write-FleetPowerOnReport.ps1          # Prints what power-on did to each VM, before the readiness wait.
|     |  |  |- ssh/
|     |  |  |  |- Invoke-FleetReadinessCheck.ps1        # What ensure-vms-ready.ps1 does: power on, wait router-first, check the relay, report, return the exit code.
|     |  |  |  |- Resolve-FleetReadiness.ps1            # The router-first readiness wait over every environment; one entry per VM.
|     |  |  |  |- Resolve-VmReadinessStatus.ps1         # One VM's wait, with its progress line; returns Ready or Unreachable.
|     |  |  |  `- Write-FleetReadinessReport.ps1        # Prints each VM's readiness and the Ready / Unreachable / Power-on failed counts.
|     |  |  `- network/
|     |  |     |- preflight/
|     |  |     |  |- Assert-HostNetworkPreflight.ps1   # Orchestrator: reads the host state once (switch, vEthernet, its IPv4) and routes every check's findings into one accumulator. Throws on FAIL via Assert-PreflightFindings. Gate at provision.ps1 step 4; manual entry: Test-HostNetworkPreflight.ps1. The checks are tabled under Test-HostNetworkPreflight.ps1 above.
|     |  |     |  |- Assert-PreflightFindings.ps1      # Multi-line throw collector: consolidates every FAIL finding into one operator-facing error.
|     |  |     |  |- Get-PreflightFailureErrorId.ps1   # The error ID that collector throws with, so a caller can tell a failed check from a preflight that broke.
|     |  |     |  |- Import-PreflightFunctions.ps1     # The one list of files the preflight needs. Dot-sourced by provision.ps1, the manual entry point and the orchestrator's tests.
|     |  |     |  |- Invoke-HostNetworkPreflightCheck.ps1 # The manual run: installs the network module, resolves the WAN adapter, runs the preflight, re-lays the SSH relay after a repair, returns exit code 0 / 1 / 2.
|     |  |     |  |- New-PreflightFinding.ps1          # The one place a finding (Status / Label / Detail) takes its shape; refuses a status outside PASS, WARN, FAIL.
|     |  |     |  `- checks/                           # One check per file; each takes the host snapshot it needs and RETURNS findings rather than printing. The loader dot-sources the folder wholesale.
|     |  |     |     |- Test-ConnectedRouteToSubnet.ps1    # Check 4.
|     |  |     |     |- Test-ElevatedSession.ps1           # Check 0.
|     |  |     |     |- Test-HostVmIpCollision.ps1         # Check 5.
|     |  |     |     |- Test-HostVNicReady.ps1             # Check 2.
|     |  |     |     |- Test-InternetRouteThroughWan.ps1   # Check 8.
|     |  |     |     |- Test-IsCurrentSessionElevated.ps1  # The WindowsPrincipal admin predicate check 0 asks, kept apart so a test can decide it.
|     |  |     |     |- Test-SwitchMacExpectation.ps1      # Check 3.
|     |  |     |     `- Test-VmSwitchPresent.ps1           # Check 1.
|     |  |     |- Assert-WorkloadReachableViaRouter.ps1 # Workload-side reachability gate: SSHs through the router VM jump host to a workload's private IP. Surfaces dead workloads before per-VM dispatch.
|     |  |     |- Get-DefaultIcsRouterAddress.ps1      # The static address a router VM takes on the ICS network in the documented layout; where the manual preflight re-lays the relay.
|     |  |     |- Get-HostNetworkRepairCommand.ps1     # The command that repairs the host network and re-lays the relay; every report of a broken relay names it.
|     |  |     |- Get-IcsHostAddress.ps1               # The address ICS hardcodes for the host side of the network it shares into.
|     |  |     |- Get-InternetRoute.ps1                # The route Windows would use to reach the internet; hides Find-NetRoute's two-object answer.
|     |  |     |- Get-RouterSshRelayListenPort.ps1     # The host-side port of the controller -> router SSH relay.
|     |  |     |- Get-VmAdapterIPv4.ps1                # Pure helper: extracts IPv4 from VMNetworkAdapter objects under StrictMode (PSObject.Properties guard + IPv4 anchor regex).
|     |  |     |- Invoke-RouterAccessCheck.ps1         # The manual relay check: installs the network module, lists the configured relay, probes it, returns exit code 0 / 1 / 2. Manual entry: Test-RouterAccess.ps1.
|     |  |     |- Invoke-RouterFirewallUpdate.ps1      # Updates every router in a config: builds its ruleset, pushes it, runs the readiness check. Manual entry: Update-RouterFirewall.ps1.
|     |  |     |- Test-FleetRouterRelay.ps1            # ensure-vms-ready's relay check: probes the relay once a VM is up in a fleet with a router, prints OK or FAIL and the repair.
|     |  |     |- Update-RouterFirewallRuleset.ps1     # Replaces a running router's nftables ruleset over SSH: stage, check with nft, back up, load.
|     |  |     |- Resolve-WanAdapterName.ps1           # The WAN adapter ICS shares: the operator's choice, else the wireless adapter that is Up.
|     |  |     |- Resolve-ExistingRouterIp.ps1        # Router-IP lookup from existing Hyper-V state when the router is already up (reconcile path).
|     |  |     `- Remove-LegacySingletonNat.ps1       # Idempotent NetNat + host vNIC cleanup at a given gateway IP. Shared by Invoke-NetworkSetup (provision) and Invoke-NetworkTeardown (deprovision); also exports Test-IpInPrefix.
|     |  |- up/
|     |  |  |- config/
|     |  |  |  |- Assert-EnvironmentConsistency.ps1 # Per-env preflight: shared gateway/subnet, exactly-one router per env, gateway = router's privateIpAddress. Built on Group-VmsByEnvironment.
|     |  |  |  `- Select-VmsForProvisioning.ps1     # Pre-flight VM-existence and IP-conflict checks; dispatches the per-env preflight to Assert-EnvironmentConsistency before any per-VM classification
|     |  |  |- disk/
|     |  |  |  |- Invoke-DiskImageAcquisition.ps1  # Downloads, converts, caches base VHDX
|     |  |  |  `- Invoke-BaseImagePatch.ps1        # Patches base image via WSL2 (datasource, sshd order, netplan, acl)
|     |  |  |- jdk/
|     |  |  |  |- Resolve-AdoptiumRelease.ps1            # Resolves version granularity via Adoptium v3 API
|     |  |  |  |- Invoke-JdkAcquisition.ps1              # Downloads + verifies tarball, writes lockfile pin
|     |  |  |  |- Get-JdkBinariesForSymlinking.ps1       # Enumerates the JDK bin/ dir on the VM for /usr/local/bin symlink wiring
|     |  |  |  |- JdkProvider.Get-DesiredVersions.ps1    # Reconciler op: parses javaDevKit into typed Spec records
|     |  |  |  |- JdkProvider.Get-InstalledVersions.ps1  # Reconciler op: reads JDK manifests from the on-VM store
|     |  |  |  |- JdkProvider.Install-Version.ps1        # Reconciler op: extracts tarball, writes profile.d + symlinks, records manifest
|     |  |  |  |- JdkProvider.Uninstall-Version.ps1      # Reconciler op: manifest-driven teardown of one JDK install
|     |  |  |  `- Get-JdkProvider.ps1                    # Composes the four ops into an IToolchainProvider object
|     |  |  |- dotnet/
|     |  |  |  |- Resolve-DotnetSdkRelease.ps1             # Resolves version granularity via Microsoft's release-metadata feed
|     |  |  |  |- Invoke-DotnetSdkAcquisition.ps1          # Host-side .NET SDK tarball prefetch + lockfile pin
|     |  |  |  |- Invoke-DotnetToolAcquisition.ps1         # Host-side .nupkg prefetch with SHA-512 + nuget.org repo-signature verification
|     |  |  |  |- nuget-trusted-signers.config             # Pinned nuget.org trusted-signers config used by 'dotnet nuget verify'
|     |  |  |  |- DotnetSdkProvider.Get-DesiredVersions.ps1   # Reconciler op: parses dotnetSdk into a typed Spec
|     |  |  |  |- DotnetSdkProvider.Get-InstalledVersions.ps1 # Reconciler op: reads SDK manifests from the on-VM store
|     |  |  |  |- DotnetSdkProvider.Install-Version.ps1       # Reconciler op: extracts tarball, writes profile.d, symlinks, manifest
|     |  |  |  |- DotnetSdkProvider.Uninstall-Version.ps1     # Reconciler op: manifest-driven teardown of one SDK install
|     |  |  |  |- Get-VmDotnetToolChildren.ps1             # Predicts child-manifest entries for the SDK manifest's `children` array
|     |  |  |  |- Get-DotnetSdkProvider.ps1                # Composes the SDK ops into an IToolchainProvider; closes over the derived child-manifest entries
|     |  |  |  |- DotnetToolsProvider.Get-DesiredVersions.ps1   # Reconciler op: parses dotnetTools into typed Spec records
|     |  |  |  |- DotnetToolsProvider.Get-InstalledVersions.ps1 # Reconciler op: reads tool manifests from the on-VM store
|     |  |  |  |- DotnetToolsProvider.Install-Version.ps1       # Reconciler op: stages .nupkg, dotnet tool install, /usr/local/bin symlinks, manifest
|     |  |  |  |- DotnetToolsProvider.Uninstall-Version.ps1     # Reconciler op: ownership-bounded teardown of one tool install
|     |  |  |  `- Get-DotnetToolsProvider.ps1              # Composes the tools ops into an IToolchainProvider; sets ParentProvider = 'dotnetSdk'
|     |  |  |- powershell/
|     |  |  |  `- Resolve-PowerShellRelease.ps1    # Resolves a pwsh version pin via the GitHub releases API and pins the SHA-256 from the release's hashes.sha256. No reconciler provider alongside it: the Ansible flow is the only consumer of the `powershell` field.
|     |  |  |- acquire/
|     |  |  |  `- Invoke-VmAcquisitions.ps1        # Per-VM host-side acquisition orchestrator; dispatches each per-software acquirer guarded by its opt-in field
|     |  |  |- post/
|     |  |  |  |- Invoke-VmPostProvisioning.ps1    # Per-VM transport orchestrator (file server + SSH + cloud-init wait), dispatches steps; throws fatally on cloud-init non-zero exit with a pointer at the diagnostics folder
|     |  |  |  |- Wait-CloudInitFinished.ps1       # Polls 'cloud-init status' over SSH; streams a dot per poll (line-wraps every 60), returns elapsed/budget/status so the caller stamps a summary line. 600s wall-clock cap.
|     |  |  |  |- Invoke-VmFilesDispatch.ps1       # Single-vs-bulk router for the 'files' step entries (presence of 'pattern' = bulk). Owns the operator-visible "[files] processing N entry(s)" cadence and the JSON-order contract.
|     |  |  |  |- Assert-RouterReady.ps1           # Strict post-cloud-init check of a router VM's full state: IPv4 forwarding, nftables + dnsmasq active, MASQUERADE/FORWARD nft rules, INPUT drops by default and admits SSH on ext0, priv0 carries the private IP. Fail-fast at provision time.
|     |  |  |  |- Invoke-CloudInitDiagnostics.ps1  # Captures cloud-init-output.log + cloud-init.log + netplan + reachability into <vhdPath>/diagnostics/<vmName>/<timestamp>/ alongside console.log. Fires on every post-provisioning run, not just failures.
|     |  |  |  |- Invoke-SerialConsoleCapture.ps1  # Mirrors the VM's serial console to console.log during VM-creation wait.
|     |  |  |  |- New-DiagnosticSshClientWrapper.ps1 # Wraps the real SshClient with a tee-to-file logger covering the whole post-provisioning phase (writes ssh.log next to console.log).
|     |  |  |  `- Set-EnvironmentVariables.ps1     # Step: writes a managed block of NAME="VALUE" lines into /etc/environment via Infrastructure.HyperV's Set-VmEnvironmentVariables
|     |  |  |- network/
|     |  |  |  |- Invoke-HostNetworkSetup.ps1     # provision.ps1's host network phase: legacy NAT, switches, preflight, the SSH relay, and each workload's router as _RouterVm
|     |  |  |  `- setup-network.ps1               # Per-env wrapper around Remove-LegacySingletonNat; switch creation lives in Initialize-PrivateSwitch / Initialize-ExternalSwitch
|     |  |  |- seed/
|     |  |  |  |- generate-seed-iso.ps1           # Builds cloud-init seed ISO
|     |  |  |  |- Invoke-FleetSeedIsoGeneration.ps1 # Writes each new VM's seed: the router seed for a router, the workload seed otherwise
|     |  |  |  |- Get-RouterManagementAddress.ps1 # The one address a router takes SSH from on its upstream side (its gateway; empty under external DHCP).
|     |  |  |  |- New-RouterDnsmasqConf.ps1       # Builds the router's /etc/dnsmasq.d/router.conf.
|     |  |  |  |- New-RouterNftablesConf.ps1      # Builds the router's whole /etc/nftables.conf. Shared by the seed and by Update-RouterFirewallRuleset.
|     |  |  |  |- New-StaticNetplanYaml.ps1       # Builds netplan v2 YAML for the VM's static NIC (embedded in user-data write_files)
|     |  |  |  `- iso.ps1                         # IMAPI2 ISO creation helper
|     |  |  `- vm/
|     |  |     |- create-vm.ps1                   # Creates, boots, and polls each VM
|     |  |     `- Invoke-FleetVmCreation.ps1      # Creates each new VM on its primary switch, then lays the relay to a router whose address creation revealed
|     |  `- down/
|     |     |- network/
|     |     |  `- teardown-network.ps1         # Per-env teardown: delegates legacy NetNat + host IP cleanup to Remove-LegacySingletonNat, then removes the Private switch when empty
|     |     `- vm/
|     |        `- remove-vm.ps1               # Stops, removes VM, deletes VHDX and config dir
|     `- Ansible/           # Slice: on-VM toolchain + file + env var push (Common-Ansible bridge)
|        |- ops/            # Stage-ToolchainArtifacts.ps1 (reuses PowerShell/up resolvers), provision-toolchains.sh, provision-files.sh, provision-env.sh, imports/
|        |  `- staging/     # Stage-ToolchainArtifacts.ps1's functions, one per file: the relay pre-check, the desired-state read, resolve, download and verify, and the orchestrator
|        |- playbooks/      # provision-toolchains.yml, provision-files.yml, provision-env.yml
|        `- requirements.yml
|- Tests/
|  |- shared/               # Unit tests for shared/ (setup-secrets)
|  |- PowerShell/           # Mirrors the PowerShell reconciler slice
|  |  |- common/            # Unit tests for common/ helpers (config, diag, modules, network, power, ssh, ui)
|  |  |- up/                # Unit tests for up/ (config, disk, jdk, dotnet, powershell, seed, network, post, reconciler, vm)
|  |  `- down/              # Unit tests for down/ (network, vm)
|  `- Ansible/              # Mirrors the Ansible slice
|     |- ops/               # Stage-ToolchainArtifacts integration suite, ops/ bash helpers; staging/ holds one unit suite per staging function
|     `- playbooks/         # The playbooks' own rules, run against a fixture fleet with the substrate roles stubbed
|- scripts/
|  |- Run-Tests.ps1                       # Unit-test runner (delegates to Common-PowerShell)
|  |- Run-IntegrationTests.ps1            # Docker-host integration runner (delegates to Common-PowerShell)
|  |- Run-IntegrationTests-AgainstDockerTarget.ps1  # Docker-target integration runner
|  |- run-ci-yaml-and-bash.sh / run-ci-yaml-and-bash.bat              # MAIN local runner: full lint suite + bats tests (Common-Automation engine)
|  |- run-lint-yaml-and-bash.sh / run-lint-yaml-and-bash.bat          # Lint half only (cross-cutting linters via Common-Automation + composer ansible-lint)
|  |- run-lint-ansible.sh                                             # Composer ansible-lint via the shared Common-Ansible controller venv
|  |- run-tests-bash.sh / run-tests-bash.bat                          # Bats test half only
|  `- fix-permissions.sh / fix-permissions.bat  # Re-stage +x on tracked *.sh via the shared engine
`- README.md
```

Each scenario follows the `hypervisor/guest-os/` convention. Future scenarios
(e.g. `hyper-v/windows-server/`, `vmware/ubuntu/`) extend the tree without
changing the root structure. Each scenario folder is self-contained - its own
scripts, its own secrets setup, its own README if needed.

Within a scenario, the tree splits into three self-contained slices - the same
`shared` / `PowerShell` / `Ansible` convention every consumer in the fleet
carries: `shared/` holds the cross-impl vault writer (`setup-secrets.ps1`) both
toolchain implementations read; `PowerShell/` holds the host-driven PowerShell
reconciler (the `provision` / `deprovision` entry scripts and their
`common` / `up` / `down` helpers); `Ansible/` holds the on-VM toolchain-push
flow that bridges to Common-Ansible.

**Recommended specs for a self-hosted GitHub Actions runner:**

| Resource | Value  | Reasoning                                                                          |
|----------|--------|------------------------------------------------------------------------------------|
| vCPU     | 2      | Realistic minimum with Docker; stack multiple VMs on a well-resourced host         |
| RAM      | 4 GB   | Leaves headroom for 6-7 VMs on a 64 GB host                                       |
| Disk     | 40 GB  | Covers Ubuntu base (~5 GB), runner agent, Docker image cache, and workspace        |
| OS       | 24.04  | Current LTS; matches the `ubuntu-24.04` GitHub-hosted runner label for parity     |
