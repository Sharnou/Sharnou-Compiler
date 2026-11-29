# DGA-GFX-0.5H.4 — Manifest-Backed Native Win64 Typed Imports

**Tracking issue:** [#56](https://github.com/Sharnou/Sharnou-Compiler/issues/56)  
**Parent candidate:** DGA-GFX-0.5H.3, draft PR [#55](https://github.com/Sharnou/Sharnou-Compiler/pull/55)  
**H.4 branch:** `devagent-gfx-h4-native-typed-imports-20261129`  
**Base commit:** `34c710f6ae49dab1d6f9e665808c5d0d3f091dca`  
**Status:** GENERATED / DESIGN CANDIDATE / IMPLEMENTATION NOT STARTED

## 1. Objective

Convert the H.1 native Windows network ABI contract from static documentation into a compiler-enforced, fail-closed, manifest-backed Win64 import and call-lowering system.

The first H.4 deliverable is the compiler, PE linker/verifier and ABI foundation. It is not a native network client. H.4 must demonstrate that Sharnou can type-check an explicitly approved native API import, lower its call under the Windows x64 ABI, emit a correct PE32+ import table, independently verify the final import table, and execute a harmless local Windows API probe.

The eventual transport remains Sharnou-owned. Windows Winsock, Schannel and Crypt32 are operating-system APIs, not external search, tokenizer or inference services.

## 2. Starting evidence and source identities

H.3 was exact-head qualified on Windows at commit `34c710f6ae49dab1d6f9e665808c5d0d3f091dca`, pull-request run [46202779801](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46202779801): H.1 19/19, H.2 28/28, H.3 21/21, inherited DGA-GFX 198/198; total **266/266**. This evidence qualifies the managed bootstrap and its test boundary, not native Sharnou imports.

The H.3 base contains these H.1 ABI artifacts:

| Artifact | Identity |
|---|---|
| `Projects/DevAgent/Abi/GfxNativeWin64NetworkAbi.v1.json` | blob `3d51a7b71f32c5e1a8c5b86411869193ef3b1524` |
| `Schemas/DevAgent/GfxNativeWin64NetworkAbi.v1.schema.json` | blob `cff882ff0387fdb1bcae00d223e59bfef7828453` |
| `Stage0/SharnouCompiler.ps1` | blob `ee01ef77b068df5d149934fbf463c43b34c54bf3` |

The manifest declares 53 types, 17 structures and 21 API imports across exactly three approved networking/TLS modules: `Ws2_32.dll`, `Secur32.dll` and `Crypt32.dll`.

The audited H.3 Stage0 source is still the pre-ABI-integration compiler implementation. In particular, the H.3 branch does not already contain PR #16/#17 stack-probe/unwind integration, the 16-argument ABI runtime candidate or the newer checked IAT stack-argument emitter. H.1's manifest is not consumed by Stage0.

## 3. Mandatory ABI prerequisite — integration, not assumption

Two separate candidate branches contain relevant ABI work. They are not part of the H.3 branch and neither may be treated as merged or automatically accepted.

### 3.1 PR #16 — stack probing and unwind metadata

- PR: [#16](https://github.com/Sharnou/Sharnou-Compiler/pull/16), currently OPEN and UNMERGED.
- Current PR head: `2b5e293a053b82925ddac4d07668114323f7fa08`.
- Exact-head Windows run: [45705885349](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45705885349), SUCCESS.
- Candidate adds a page-by-page stack probe, .pdata/.xdata, the PE exception directory, x64 UNWIND_INFO, verifier checks and a multi-page native frame test.

### 3.2 PR #17 — runtime ABI and baseline integration

- PR: [#17](https://github.com/Sharnou/Sharnou-Compiler/pull/17), currently OPEN / DRAFT / UNMERGED.
- Current PR head: `3272a095dd697541f7f3fd4d0a6636178028b8ca`.
- Code-bearing ABI commit: `8c14261c3b2154dc115f935271f93389637246e1`.
- Exact-head Windows runs: [45719391264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45719391264) and [45719391201](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45719391201), SUCCESS.
- Candidate includes the PR #16 ABI work, up to 16 generated-function arguments, runtime nonvolatile-register and RSP-alignment sentinels, argument-order and return-value tests, and a checked IAT stack-argument emitter.
- The first four imported-call register arguments are still manually prepared at call sites; a complete signature-driven register-and-stack marshaller is not established.

### 3.3 Required reconciliation

Before implementing H.4 imports:

1. Compute and record the actual merge bases and changed-file/blob inventories for H.3, PR #16 and PR #17.
2. Review compiler, verifier, test-runner and baseline changes for overlap with the H.3 parent chain.
3. Integrate only the minimal reviewed ABI source and test changes into the isolated H.4 branch.
4. Preserve the H.3 managed transport and its 266-case qualification unchanged.
5. Complete the remaining Issue #1 requirements: signature-driven preparation of all register and stack arguments, and an OS-level unwind-walk/exception-dispatch qualification using Windows runtime unwind facilities.
6. Keep Issue #1 OPEN until its full acceptance conditions pass.

Do not blindly cherry-pick PR #16 or #17, silently assume their code is present, or weaken ABI requirements to make H.4 compile. If the integration cannot preserve the H.3 branch and frozen baselines, H.4 is BLOCKED.

## 4. Implementation sequence

### H.4.0 — ABI foundation reconciliation

- Carry forward page-by-page stack probing for large frames.
- Carry forward correct .pdata/.xdata and PE exception-directory emission and validation.
- Preserve 16-byte call-site alignment, 32-byte shadow space, stack argument placement, nonvolatile register rules and the existing 16-argument generated-function ceiling.
- Add the missing Windows OS unwind walk/exception-dispatch test; custom parsing of unwind bytes alone is not enough.
- Convert all imported-call lowering to one signature-driven path. Call sites must not manually preload RCX/RDX/R8/R9.

### H.4.1 — Strict manifest consumer and native type model

- Parse the versioned ABI JSON and schema deterministically.
- Reject unknown JSON properties, unsupported schema versions, duplicate module/symbol identities, unresolved type references, invalid pointer directions, structure overlap, structure overflow, alignment violations and unsupported widths.
- Resolve imports exclusively through stable manifest identities. Never accept arbitrary caller-provided DLL names, symbol names, ordinals or function addresses.
- Model fixed-width signed/unsigned values, pointer-width values, distinct SOCKET/HANDLE/SEC_HANDLE types, UTF-16 pointers, and the exact structure layouts declared in v1.
- Preserve constness, IN/OUT/INOUT direction, ownership and pointer lifetime in the typed signature.
- Do not add unrestricted pointer arithmetic, arbitrary pointer casts, by-value aggregate passing, variadic imports or non-null callbacks.
- Account for all 53 declared types and 17 structures. Unsupported semantics must be rejected, not approximated.
- Define any source-level declaration syntax only after inspecting the real Stage0 lexer, parser, AST and type-checking code. A sample syntax is not an implemented compiler feature.

### H.4.2 — Signature-driven Windows x64 call lowering

- Assign all four positional integer/pointer register arguments (RCX, RDX, R8, R9) from the manifest signature.
- Marshal all remaining arguments through correctly aligned stack slots after the 32-byte shadow store.
- Keep RSP 16-byte aligned at every call boundary and preserve all required nonvolatile state.
- Enforce exact argument count, parameter widths, signedness, pointer direction, return type and error domain.
- Cover higher-arity manifest signatures, including 9-argument `AcquireCredentialsHandleW` and 12-argument `InitializeSecurityContextW`.
- Reject floating-point, vector, variadic, callback, by-value structure and unbounded-buffer imports in ABI v1 unless a separately reviewed extension defines them.

### H.4.3 — Manifest-backed PE32+ import emission

- Emit only imports actually referenced by compiled code.
- Generate correct PE32+ import descriptors, DLL-name strings, hint/name records, import lookup thunks, IAT thunks, null terminators, alignment, section bounds and import data-directory RVAs.
- Preserve existing KERNEL32/USER32 imports required by existing compiler/runtime code; the three-module H.1 allow-list applies to the new graphics/network API surface, not to unrelated existing runtime imports.
- Reject arbitrary DLLs, ordinal imports, delay imports, duplicate/conflicting imports, malformed names, overlapping tables, out-of-range RVAs and unbounded lookup structures.
- Do not add LoadLibrary/GetProcAddress escape paths.

### H.4.4 — Independent PE import verification

- Extend the Sharnou PE verifier to parse the final emitted PE32+ import directory independently of source declarations or compiler logs.
- Validate each imported DLL and symbol, lookup/IAT correspondence, 64-bit thunk width, null termination, hint/name records, section mapping, RVA bounds and duplicate policy.
- Compare the actual final import set against the exact referenced subset of the versioned manifest.
- The final executable's actual import table is authoritative evidence of what it imports.

### H.4.5 — Bounded native ABI smoke probe

Produce one genuine PE32+ executable using Sharnou's own compiler on Windows CI.

The initial runtime probe is deliberately limited to:

1. Call `WSAStartup(0x0202, &WSADATA)`.
2. Verify the returned status and initialized output structure.
3. Call `WSACleanup()` exactly once after successful startup.
4. Verify cleanup and process exit status.

This probe may initialize the local Windows socket provider. It must not perform DNS resolution, create or connect a socket, send network traffic, contact a public host, or enable the crawler.

The run must inspect the executable's actual imports with the repository PE verifier and retain executable/compiler/verifier hashes, exit code, exact stdout/stderr and cleanup result.

This probe does not qualify TLS or HTTPS.

### H.4.6 — Frozen regression and security gates

On the same final Windows head, run:

- The exact frozen M1-M6 83-case baseline from its pinned archive, verifying archive/compiler/verifier/test-file identities before execution.
- H.1, H.2 and H.3 focused suites.
- All 198 inherited DGA-GFX 0.5G/F/E/D/C/B/A/0.3/0.4 regressions.
- Stage 7A, Stage 5 collection imports, stack-probe/unwind, runtime ABI and Windows OS unwind tests.
- Positive and negative compiler, ABI-layout, import-table, argument-order, error-domain and cleanup fixtures.

Preserve ASCII / UTF-8 without BOM. Do not install or download a toolchain or dependencies.

## 5. Explicit non-goals and security boundary

H.4 does **not** implement or activate:

- DNS resolution or network socket connection.
- HTTP requests, native TLS or Schannel handshakes.
- Public crawling, automatic seed discovery or background network workers.
- Arbitrary DLL loading, generic unrestricted FFI, import ordinals or dynamic symbol lookup.
- External search services, external tokenizers or external inference engines.
- Model activation, model-facing process execution, autonomous patching or expanded process authority.
- Changes to Phase 2B.8/R5, AppContainer, SCM, service identity, protected keys, journal or security broker.

No default-branch merge, release, executable publication or production deployment is part of this milestone.

## 6. Acceptance criteria

H.4 is accepted only when all of the following are true on one exact Windows-tested head:

1. ABI prerequisite code is reconciled with source identities and the remaining Issue #1 gates pass.
2. Stage0 consumes the H.1 v1 manifest and rejects all unsupported or non-allowlisted signatures.
3. Register and stack arguments are both generated from the same signature descriptor; no manual imported-call register setup remains.
4. PE32+ import emission is correct and the repository verifier independently proves the final executable's actual import set.
5. The Sharnou-generated WSAStartup/WSACleanup probe succeeds and cleans up exactly once without network traffic.
6. The frozen 83-case M1-M6 baseline passes.
7. H.1/H.2/H.3 plus all 198 inherited DGA-GFX regression cases pass on the same exact head.
8. Stack-probe, unwind, runtime ABI and OS-level unwind-walk probes pass.
9. Model readiness remains BLOCKED; no crawler, TLS or network authority is activated.
10. Exact commit, compiler/verifier/executable/test hashes, run URL, test counts, exit codes and raw logs are recorded. Any later documentation-only head requires a new exact-head Windows run.

## 7. Follow-on roadmap

- **H.5 — Native Winsock resolver and pinned socket lifecycle:** one complete A/AAAA result set, conservative address policy, numeric sockaddr connect, peer endpoint verification, bounded I/O and deterministic cleanup. No TLS yet.
- **H.6 — Native Schannel and Crypt32 TLS:** handshake token loop, original DNS identity, protocol policy, certificate-chain/name/revocation validation and exact credential/context/buffer cleanup over the pinned socket.
- **H.7 — Native bounded HTTP/1.1 and crawler integration:** bounded headers/body/deadline, strict framing, redirects disabled, per-origin rate limit and robots/sitemap/page requests sharing one transport.
- **H.8 — Controlled native interoperability qualification:** local adversarial fixtures first; separately reviewed limited public smoke tests only after explicit approval.

These follow-on milestones are planning entries, not implementation authorization before H.4 acceptance.

## 8. Current disposition

**H.4: DESIGN CANDIDATE / DEPENDENCY RECONCILIATION REQUIRED / IMPLEMENTATION NOT STARTED.**

H.3 remains Windows-qualified at its exact PR head with 266/266 tests. The H.4 branch is intentionally isolated and begins from that exact H.3 commit. PR #16/#17 ABI work remains separate and unmerged. No native API import is claimed to work on the H.3 base.

 
## 9. H.4.0 dependency reconciliation - 2026-11-29

The immediate H.4 priority is tracked by [issue #58](https://github.com/Sharnou/Sharnou-Compiler/issues/58). The source graph and blob audit is recorded in [DGA-GFX-0.5H.4.0-ABI-FOUNDATION-RECONCILIATION.md](DGA-GFX-0.5H.4.0-ABI-FOUNDATION-RECONCILIATION.md).

PR #17 is the preferred ABI candidate for a path-limited transplant because it is a strict descendant of PR #16. H.3 and the ABI branches diverge from common base `f80dae6fc6efccce84bc733a7529664085b3250e`; the H.3 Stage0 and PE verifier blobs are unchanged from that base. No whole-branch merge is permitted. PR #18 is excluded because it bundles the distinct process-broker track, and its recorded ABI runs point to an older commit than its current head.

Two ABI closure gaps are confirmed in source: PR #17's IAT helper marshals stack arguments only while call sites manually prepare RCX/RDX/R8/R9; and no Windows OS `RtlVirtualUnwind` runtime test was identified. The baseline runner sets `members_verified_against_original_sha256_manifest=false`; M1-M6 provenance and the distinct R25-R4 archive comparison remain open.

**H.4.0-A static graph/blob reconciliation: COMPLETE. H.4.0-B/C/D/F: NOT STARTED. H.4.0-E: BLOCKED.** Issues #1 and #9 remain open. No native imports, networking, TLS, crawling, model activation or process authority are enabled.
