# DGA-0.3 persistence support boundary

**Scope:** DGA-0.3C.1 implementation contract for the retained PR #44 candidate.  
**Disposition:** implementation candidate only; C.1 is not qualified until exact-head Windows evidence is completed and inspected. DGA-0.3 remains DEFER / NOT ACCEPTED.

## Enforced storage boundary

The journal accepts a state directory only on a Windows NT host and only when all of the following are true:

1. The supplied path is fully qualified, local and non-UNC.
2. No existing path ancestor is a reparse point.
3. The resolved volume is ready and reports `DriveType.Fixed`.
4. The volume filesystem reports `NTFS` (case-insensitive comparison).

All other drive types are rejected. A fixed volume whose filesystem is not NTFS is also rejected. This includes exFAT, FAT/FAT32 and ReFS. UNC and mapped network paths are rejected. Removable, optical, RAM, unknown and other non-fixed volumes are rejected.

The checks occur in `Get-GfxStatePaths`, before the journal obtains its mutex or creates the state root, journal, checkpoint or artifact directories. Public journal operations resolve their paths through this guard before performing state mutations. An unsupported volume must therefore remain untouched by journal initialization.

The current automated negative fixture creates a disposable 128 MiB exFAT VHDX, verifies that Windows exposes it as a ready local fixed exFAT volume, calls the public initialization API, and asserts both an explicit NTFS-only rejection and absence of the requested journal root. The normal test root is separately checked and recorded as a ready local fixed NTFS volume.

## Operating-system and runtime evidence

The module explicitly rejects non-Windows hosts before path resolution. The automation also requires the native qualification suite to execute under the pinned PowerShell Core 7.7.1 runtime; the runtime is installed only in the ephemeral CI runner. The module does not claim a minimum Windows build or general runtime compatibility beyond observed exact-head evidence.

Each DGA-0.3C.1 native Windows run records:

- Windows product name and edition identifier;
- display version, current build number and Update Build Revision (UBR);
- Windows runtime description;
- PowerShell edition and exact version;
- .NET framework description;
- process and OS architectures;
- state-test volume root, drive type, filesystem, readiness, capacity and available bytes;
- the temporary NTFS and exFAT VHDX properties used by the boundary tests.

The automation pins PowerShell Core 7.7.1 in its ephemeral GitHub Actions runner and the native suite asserts that exact version and Core edition. This pin identifies the candidate's current qualification runtime; it does not add a PowerShell installation requirement to a user's PC.

OS/runtime compatibility is evidence-scoped: a successful run proves only the exact Windows edition/build/UBR and .NET/PowerShell runtime recorded by that run. It does not establish blanket support for every Windows 10, Windows 11 or Windows Server release, nor for untested runtime versions. Broader OS/runtime support requires a same-head matrix of exact Windows builds and corresponding raw logs. No Windows 10 compatibility claim is made until a Windows 10 build is actually tested.

## Durability claims explicitly not made

This storage boundary does not establish power-loss durability. `FileStream.Flush(true)` is a file-data flush step; the existing same-volume immutable rename and process-termination tests do not, by themselves, prove that directory-entry metadata survives abrupt power loss. DGA-0.3C.2/C.3 must separately qualify the persistence protocol and distinguish file-data durability from namespace durability. DGA-0.3C.4 remains the required abrupt-power-loss experiment. No broader durability guarantee may be inferred from passing this C.1 storage-boundary test.

## Qualification evidence required

C.1 may be considered technically qualified only after the exact candidate SHA has:
- passed the complete pinned-runtime Windows workflow;
- recorded the OS edition/build/UBR and runtime/architecture values above;
- demonstrated successful journal operations on the recorded local fixed NTFS test volume;
- demonstrated fail-closed exFAT rejection before any journal-state directory is created;
- retained complete logs, run identity and exact-head evidence for independent inspection.

A green workflow on a different SHA is stale evidence. Even a C.1 pass does not qualify DGA-0.3 overall, request independent review, unblock DGA-0.4, merge PR #44 or enable model-facing execution.
