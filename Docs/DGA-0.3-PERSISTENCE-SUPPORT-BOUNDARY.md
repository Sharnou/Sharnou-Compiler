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

## C.2 persistence operation contract (candidate; exact-head qualification pending)

The current immutable writer uses this ordered protocol:

1. Generate a unique `.pending-<GUID>.tmp` sibling in the exact destination directory.
2. Open it with `FileMode.CreateNew`, `FileAccess.Write` and `FileShare.None`; an existing temporary name is never reopened or truncated.
3. Write the complete payload. The existing instrumentation exposes a partial-write cut for process-termination testing and reports the complete intended byte count at the flush/close/rename gates.
4. Call `FileStream.Flush(true)`.
5. Dispose/close the file stream.
6. Enforce an explicit invariant that temporary and destination paths have the exact same normalized parent directory.
7. Call `[IO.File]::Move($temp, $Path)` without overwrite. A normal method return is the managed success result; an exception is retained with its HRESULT and, where mapped, its low-word Win32 error. The method itself is a void API, so no fabricated numeric success code is reported.

This same-directory guard is intentionally stricter than merely requiring matching volume roots. It makes the destination volume identical by construction for the writer, avoids cross-volume move/copy fallback semantics, and rejects a move to a different directory before calling the rename API. The producer does not use a copy/delete fallback.

The DGA-0.3C.2 native fixture observes the `temp-created`, `partial-write`, `flushed`, `closed` and `renamed` callbacks. At the close boundary it captures the temporary file's native NTFS file ID and the containing volume GUID; after rename it captures those identities again at the destination path. It verifies identical source/destination volume GUIDs, identical file IDs, complete payload length and SHA-256. The Windows-only fixture obtains file IDs with the built-in `fsutil file queryFileID` command and volume GUID paths with `mountvol /L`; these are test-time diagnostics, not runtime dependencies of the journal module.

A second fixture seeds an existing destination, attempts an immutable write to that path, and records the thrown HRESULT/Win32 error. It verifies the original destination bytes and file ID remain unchanged and that the writer leaves no `.pending-*.tmp` residue. A distinct NTFS-source/exFAT-destination fixture records both native volume GUIDs and proves the same-directory guard rejects the cross-volume commit path before invoking file rename or creating a destination.

These tests characterize file creation, flush, close and namespace rename behavior at the process/API boundary. They do **not** establish that the rename's directory-entry update is durable after power loss. `File.Move` returns no numeric native status value to the caller; the implementation records normal-return versus exception and does not invent one. No `MOVEFILE_WRITE_THROUGH` guarantee is inferred for this same-volume rename. C.3 must separately define and justify data versus namespace durability, and C.4 remains the required hard-power-loss experiment.

**C.2 status:** implementation and instrumentation are present in the existing PR #44 candidate. This section remains NOT QUALIFIED until the final exact-head push and pull-request Windows runs both pass and their complete logs are inspected. It does not qualify C.3-C.6 or DGA-0.3 overall.

## DGA-0.3C.5 — Flush/rename failure and recovery semantics

The C.5 test suite separates two evidence classes and labels them at the source:

### Controlled synthetic boundary faults

The immutable writer exposes two private test-only observation points:
- `<boundary>:before-flush`, immediately before the real `FileStream.Flush(true)` call;
- `<boundary>:before-rename`, after the same-directory invariant check and immediately before `[IO.File]::Move`.

The C.5 harness injects a uniquely labelled `InvalidOperationException` at each point. These are **synthetic boundary faults**, not native flush or rename failures. The tests require:
- the injected marker is observed at the intended point;
- the journal record/task/artifact state remains unchanged;
- the writer removes the unpublished temporary file and leaves no partial artifact;
- the journal remains integrity-valid and reports a clean recovery inventory;
- clearing the injected fault permits the exact same input and idempotency key to commit exactly one task;
- resolving the committed artifact returns the exact input length and SHA-256;
- a repeated request returns `DUPLICATE_NOOP` without appending another event.

The test output labels these cases `DGA-0.3C.5 SYNTHETIC FAULT`; it must not be cited as a Windows filesystem error.

### Native FlushFileBuffers failure at the writer's pre-flush boundary

The first exact-head attempt on `814ff5702d6a080185a2ef3dc7a24e338698f20a` exposed a flaw in the original fixture: the replacement read-only `FileStream` had no pending writes, so `Flush(true)` returned without producing the expected native error. The workflow logs recorded no exception, the operation committed, and the test correctly failed. That result is retained as a failed test, not relabelled as a PASS.

The second attempt replaced that with `System.IO.RandomAccess.FlushToDisk(SafeFileHandle)`, but the exact-head raw output again showed no exception and the native failure observations were absent. That attempt also failed and is not counted as evidence.

The current fixture binds directly to the exported `kernel32!FlushFileBuffers` API through a runtime-emitted unmanaged `calli` stub at the writer's `before-flush` observation point; it does not use `Add-Type`, a C# compilation step or an external toolchain:

1. The production writer creates and fully writes the temporary file, then the private test seam replaces the stream with a handle opened using `FileAccess.Read` only.
2. The observer invokes the actual `FlushFileBuffers(HANDLE)` export using the same native handle. The API contract requires `GENERIC_WRITE` on the file handle.
3. The fixture captures the BOOL return value and, on failure, immediately calls `GetLastError` on the same thread. It records the native error code and the corresponding HRESULT.
4. It rethrows a bounded Win32 exception at the writer's pre-flush boundary so the writer's ordinary failure-cleanup path executes.
5. The test verifies unchanged authoritative journal/task/artifact state, removal of the unpublished temporary, clean recovery inspection, successful exact retry, content re-resolution and duplicate-request no-op.

**Evidence boundary:** this direct native API failure must be observed and its error code must match before the fixture can pass. It exercises the writer's error-cleanup path at the flush boundary. It does not claim that the production stream's internal `Flush(true)` call itself receives the error; both prior fixture mechanisms failed to produce that result and remain failed history. The production path remains `FileStream.Flush(true)` when the private test seam is unset. The test seam is private, null by default and not exported. This deterministic access-rights fault does not simulate a physical disk, controller or media failure and does not qualify stable-media persistence.

### Native operating-system/filesystem errors already covered

The retained native Windows fixtures separately record:
- actual NTFS DACL denial: `UnauthorizedAccessException`, Win32 error 5 (`ERROR_ACCESS_DENIED`);
- genuine NTFS/VHDX space exhaustion: Win32 error 112 (`ERROR_DISK_FULL`), with zero authoritative artifact/task commits;
- immutable destination collision: HRESULT `0x800700B7`, Win32 error 183 (`ERROR_ALREADY_EXISTS`), preserving original destination bytes and file ID;
- cross-volume commit rejection before `File.Move`, verified with distinct native NTFS/exFAT volume GUIDs.

Those are actual OS/filesystem outcomes; the synthetic boundary tests are not substitutes for them. The current access-mask fixture calls the native `FlushFileBuffers` export directly through a runtime-emitted unmanaged `calli` stub at the writer's pre-flush boundary and checks the BOOL return plus `GetLastError`; it must produce Win32 5 before the fixture can pass. It does **not** prove an error from the production stream's internal `Flush(true)` implementation or induce a physical-device, storage-controller or media failure; those failure modes remain NOT TESTED / NOT QUALIFIED.

### C.5 exit boundary

C.5 can qualify the controlled pre-flush/pre-rename fault semantics, the API-level native `FlushFileBuffers` access-denied path at the pre-flush boundary, and the listed native denial/full-volume/collision behaviors only on an exact source SHA whose push and PR Windows workflows both pass and whose complete logs are inspected. It does not qualify an error from the production stream's internal `FileStream.Flush(true)` call, abrupt power-loss behavior (C.4), device-cache behavior, or physical storage-device/controller/media flush failure. Keep each untested failure class explicitly NOT TESTED / NOT QUALIFIED.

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

## DGA-0.3C.3 — File-data versus namespace durability contract

### File-data operation

The immutable writer calls `FileStream.Flush(true)` after writing the complete temporary-file payload and before closing the stream. The .NET API documentation says this overload flushes the stream's intermediate file buffers and the operating-system I/O buffer. This is the documented operation performed by the current writer; it is not evidence that every storage controller, device cache, hypervisor cache, host cache, or physical medium has acknowledged stable persistence under every power-loss mode. See Microsoft's [FileStream.Flush(Boolean) documentation](https://learn.microsoft.com/en-us/dotnet/api/system.io.filestream.flush).

The lower-level `FlushFileBuffers` API flushes buffers for the specified file handle; Microsoft also documents a volume-handle form that flushes all open files on the volume and requires administrative privileges. The current journal writer does not open a volume handle and does not call `FlushFileBuffers` directly. That API description is not treated as proof that this implementation has flushed a parent-directory namespace transaction. See [FlushFileBuffers](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-flushfilebuffers).

### Namespace publication operation

After the temporary stream is closed, the writer enforces same-directory source/destination paths and invokes `[IO.File]::Move($temp, $Path)` without overwrite. A normal return establishes that the managed move call returned successfully to the running process; a thrown exception is an operation failure. This is namespace publication observed by the process, not a separately verified stable-storage commit of the containing directory entry.

The current writer does not open the parent directory for a supported directory flush, does not use a native handle-based rename protocol, and does not make a directory-entry durability claim. Microsoft documents `MOVEFILE_WRITE_THROUGH` as waiting for the file to be moved on disk and expressly describes its flush guarantee for a copy-and-delete move. The current implementation performs a same-directory move and does not use that flag; the copy/delete wording must not be extrapolated into a qualified same-volume rename or parent-directory persistence guarantee. See [MoveFileEx](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-movefileexa).

Likewise, the current implementation uses `FileStream` rather than opening the temporary file with `CreateFile` and `FILE_FLAG_WRITE_THROUGH`. Microsoft describes that flag as bypassing intermediate cache for writes and notes that hardware support affects write-through behavior. This flag is not silently assumed to be active, and it is not adopted as a substitute for the required VM power-loss experiment. See [CreateFile and FILE_FLAG_WRITE_THROUGH](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew).

### Product guarantee and machine-readable disclosure

The supported product guarantee is deliberately bounded to **application-process termination and restart recovery** within the qualified local fixed NTFS / exact Windows-runtime support boundary. The journal status response exposes a `persistenceBoundary` object with these exact values:

| Field | Value | Meaning |
| --- | --- | --- |
| `fileDataFlushOperation` | `FILESTREAM_FLUSH_TRUE_BEFORE_CLOSE` | Identifies the file-data flush operation and ordering used by the writer; does not claim universal stable-media persistence. |
| `namespacePublicationOperation` | `SAME_DIRECTORY_FILE_MOVE_NO_OVERWRITE` | Identifies the namespace publication mechanism; does not claim the parent-directory entry is power-loss durable. |
| `processTerminationRecovery` | `RECOVERY_PATH_IMPLEMENTED` | Describes the implemented process-termination recovery path. Exact-head test qualification still depends on the full current candidate workflow. |
| `abruptPowerLossDurability` | `NOT_QUALIFIED` | Explicitly disclaims guest hard-power-off, host power loss, storage-cache loss and physical-media persistence qualification. |
| `productGuarantee` | `PROCESS_TERMINATION_RECOVERY_ONLY` | The maximum current product guarantee; no stronger durability language may be presented by status or CLI consumers. |

The marker is part of both Initialize and Inspect result objects. It is a boundary disclosure, not an approval, test result, or proof that any particular build is currently qualified. A stale or pending exact-head workflow must not be re-labelled as qualified from this marker.

**C.3 does not promote the product to power-loss durability.** Guest hard-power-off and reboot, host/hypervisor/storage-cache behavior, and any claimed stable-media guarantee remain unqualified until C.4 has actual evidence. No caught exception, child-process kill, graceful shutdown, ordinary reboot, `Flush(true)`, successful `File.Move`, or hash verification can substitute for that experiment.

### C.3 acceptance

C.3 requires a same-head Windows workflow that:
- parses and runs the updated journal module and regression suite;
- asserts the exact `persistenceBoundary` values in the public status API;
- verifies Initialize and Inspect CLI results preserve the same values;
- asserts the product guarantee remains exactly `PROCESS_TERMINATION_RECOVERY_ONLY` and abrupt power-loss remains `NOT_QUALIFIED`;
- retains complete logs and the exact source SHA.

C.3 qualification establishes that the product's advertised guarantee is bounded and machine-readable. It does **not** qualify C.4. C.4 remains the required abrupt-power-loss experiment.

## Qualification evidence required

C.1 may be considered technically qualified only after the exact candidate SHA has:
- passed the complete pinned-runtime Windows workflow;
- recorded the OS edition/build/UBR and runtime/architecture values above;
- demonstrated successful journal operations on the recorded local fixed NTFS test volume;
- demonstrated fail-closed exFAT rejection before any journal-state directory is created;
- retained complete logs, run identity and exact-head evidence for independent inspection.

A green workflow on a different SHA is stale evidence. Even a C.1 pass does not qualify DGA-0.3 overall, request independent review, unblock DGA-0.4, merge PR #44 or enable model-facing execution.
