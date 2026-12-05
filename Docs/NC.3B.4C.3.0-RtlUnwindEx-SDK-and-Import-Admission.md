# NC.3B.4C.3.0 — Windows SDK and RtlUnwindEx import admission

**Status:** implementation candidate; exact-head Windows qualification pending.  
**Qualified predecessor:** C2C `2035d416bc5997175ad9a6f126fd1832d0db5dd9`.  
**Branch:** `nc/nc-3b-4c-3-os-mediated-catch-unwind`.  
**Successor:** C3.1 scope/catch selection remains blocked until C3.0 passes both exact-head Windows gates.

## Objective

Freeze the normative Windows x64 API declaration and the exact PE import surface required by a later OS-mediated catch transfer. C3.0 admits the API into a compiler-owned test DLL and proves the Windows loader resolves the final IAT. It does not call the API or transfer control.

The selected API candidate is `RtlUnwindEx`. Its six-parameter form carries the target frame, target instruction pointer, exception record, return value, machine context and optional unwind history table. The four-parameter `RtlUnwind` form is captured as an alternative for comparison, not treated as an interchangeable substitute.

Normative references:
- [Microsoft Learn — RtlUnwindEx](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwindex)
- [Microsoft Learn — RtlUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwind)
- [Microsoft Learn — x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64)

Documentation establishes the API contract, not the executable's import identity. The final raw PE and live loader-resolved IAT are the acceptance authority. Do not infer the DLL from the `NTSYSAPI` prefix and do not import `ntdll.dll` directly.

## Implementation

`Stage0/SharnouCompiler.ps1` exposes a narrowly gated test-only option `-EnableNativeSehCatchTransferImportTest`. It requires:
- `DynamicLibrary` output;
- the existing native SEH personality opt-in;
- the existing RaiseException test-import opt-in;
- exactly one mapped EHANDLER owner and its zero-scope map.

The hidden source intrinsic `sh_seh_unwind_import_test()` accepts zero source arguments and is admitted only inside that exact mapped owner. It emits a source-owned indirect `FF 15 disp32` callsite with six zero-valued argument slots. The call is a dead test artifact: the test never invokes the owner export and never executes `RtlUnwindEx`.

The final PE has a deliberately closed two-symbol test profile:
- one `KERNEL32.dll` import descriptor and a completely zero null descriptor;
- ILT entries for `RaiseException`, `RtlUnwindEx`, then a zero terminator;
- IAT entries at `.idata + 0xA0` and `.idata + 0xA8`, then a zero terminator;
- Import Directory size `0x28`, IAT directory size `0x18`;
- a 0x200-byte read/write, non-executable `.idata` section with all unassigned bytes zero.

The sidecar `.native-seh-rtlunwindex-callsite.json` binds the exact source/workflow commit, final PE hash, compiler owner and handler, callsite RVA/bytes, second IAT RVA, six-argument Windows x64 layout (RCX/RDX/R8/R9 plus two stack arguments), 32-byte shadow space and 48-byte stack allocation. It explicitly records API invocation/execution, catch transfer, cleanup, CPUID and XGETBV as disabled.

## Windows evidence procedure

`Tests/Test-NC3B4C3ApiImportAdmission.ps1` runs only on native Windows Server 2025 AMD64. It:
1. captures the runner-selected SDK version and SHA-256 hashes of the actual `um/winnt.h` and `Winternl.h` files; requires SDK `10.0.26100.0`;
2. extracts every matching SDK `RtlUnwindEx` and `RtlUnwind` declaration, validates each occurrence, permits only the exact `PUNWIND_HISTORY_TABLE` / `PVOID` sixth-parameter spelling variants, requires a typed `PUNWIND_HISTORY_TABLE` declaration, and records occurrence/variant counts plus the owning SDK headers for `EXCEPTION_RECORD`, `CONTEXT` and `UNWIND_HISTORY_TABLE`;
3. builds the real compiler-owned EHANDLER DLL and independently parses PE32+, section extents, Import Directory, descriptor, ILT, IAT, import-by-name records, exact callsite bytes and RIP-relative IAT target;
4. invokes the independent Sharnou PE verifier with its closed C3.0 profile;
5. loads the test DLL and `kernel32.dll` through .NET `NativeLibrary.Load`, obtains `Kernel32!RaiseException` and `Kernel32!RtlUnwindEx` through `NativeLibrary.GetExport` (the Windows loader's module/export resolution), and verifies that both live relocated IAT slots contain those exact export addresses; it releases both module references after the pointer comparisons;
6. unloads the test DLL without executing its owner export or either imported API;
7. rebuilds the frozen C2B.1 one-import profile and a default no-import DLL, independently checks their actual PE bytes, and proves the default profile remains byte-deterministic;
8. requires at least 20 malformed-import mutations to be rejected by the independent verifier.

The evidence report is `Build/NC3B/SEH4C3/c3-api-import-admission-evidence.json`. The closed JSON Schema and independent Python validator recheck exact-head/predecessor binding, SDK header hashes, exact canonical API signatures and their SHA-256 values, typed/opaque HistoryTable occurrence counts, final PE hash, raw PE imports/callsites, C2C report hash, C2B.1/default PE profile hashes, and live IAT/export identity.

## Qualification gate

Both the push and pull-request Windows Server 2025 AMD64 workflows must:
- check out the same final candidate SHA;
- rerun the required C1/C2 and inherited NC.3B predecessor suites without failures or required skips;
- parse the PowerShell harness and pass the actual Windows PE/import/live-IAT test;
- pass the closed C3.0 schema and independent Python validator;
- upload separate evidence artifacts whose contents are inspected and whose SHA-256 digests are recorded.

A harness parser pass, a generated import table or a single workflow success is not C3.0 acceptance. No successor is authorized until both workflows pass on the identical final head and both artifacts are independently inspected.

## Explicit non-goals and safety boundary

C3.0 does not:
- invoke `RtlUnwindEx` or `RtlUnwind`;
- choose a catch scope or select a target frame/IP;
- alter the saved Windows `CONTEXT`, synthesize an unwind, or transfer control;
- run EHANDLER/UHANDLER callbacks beyond the already-qualified C2C entry proof;
- execute cleanup, own exception objects, release/rethrow, or implement cross-module propagation;
- enable production dispatch, CPUID, or XGETBV.

The two-symbol C3.0 profile is test-only. C2B.1's one-symbol RaiseException profile and the default import-free DynamicLibrary profile must remain independently accepted and unchanged. C3.1 scope selection, C3.2 actual OS-mediated transfer and C3.3 end-to-end qualification remain blocked until this gate passes.

## SDK declaration multiplicity correction — 2026-12-05

The first runtime SDK parser correctly found four `NTSYSAPI VOID NTAPI RtlUnwindEx` declarations in the installed `winnt.h`, so an exactly-one-textual-match rule was too strict. A second candidate then established that the occurrences normalize to two variants: the public typed `PUNWIND_HISTORY_TABLE HistoryTable` form and a `PVOID HistoryTable` spelling. The corrected parser no longer treats repeated architecture-guarded declarations as duplicates that may be ignored. It validates every match, requires the first five parameters in the exact order and types, admits only those two sixth-argument pointer forms, requires at least one typed history-table declaration, and records occurrence counts. The evidence's canonical `RtlUnwindEx` signature and signature hash use the documented typed form. `RtlUnwind` remains a separately checked exact four-parameter alternative. The independent Python validator recomputes both declaration hashes and checks the closed counts/variant rule.

This refinement does not invoke `RtlUnwindEx`, does not decide the later catch target, and does not enable control transfer. C3.0 remains NOT YET WINDOWS-QUALIFIED until the corrected final head passes both exact-head Windows workflows and both artifacts are inspected.
