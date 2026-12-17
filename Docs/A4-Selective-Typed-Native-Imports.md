# A4 — Selective Typed Native Win64 Imports

**Status:** implementation candidate; exact-head Windows execution required.
**Base:** `915ca1cfd9b6bd2644744a6964cdb5319ebf4e67`.

This is a selective port of a reusable Microsoft x64 call planner onto the current Stage0 source. It does not transplant the older DevAgent branch, its project paths, network/TLS catalogue, or broad Stage0 edits.

The source-visible import registry is limited to `GetCurrentProcess`, `GetProcessId`, `GetCurrentProcessId`, and `IsProcessorFeaturePresent` from `KERNEL32.dll`, with fixed `HANDLE`, `DWORD`, and `BOOL` signatures. The compiler rejects unregistered imports, unsupported type classes, and pointer/scalar mismatches.

The generated call path stages arguments once, applies the Microsoft x64 register/stack plan, reserves shadow space, preserves call-site alignment, invokes the statically linked IAT slot, and normalizes scalar returns. The PE import table receives a distinct descriptor and IAT range; existing D3D11 intrinsics and import mappings remain present.

The Windows fixture exercises a real full-width pseudo-HANDLE return/pass-through, DWORD return, BOOL return, two negative compile cases, repository PE verification, and a second independent parser of the final PE import directory. It performs no network, TLS, Schannel, certificate, COM or callback activity.

Acceptance is not implied by this document. A4 remains pending until an exact-head Windows run succeeds and its executable and evidence artifact are inspected.
