# NC.3B.4B.3 — Independent Raw-PE SHAR_EH_DATA_V1 Verifier

**Status:** implementation candidate; exact-head Windows qualification required  
**Parent:** qualified NC.3B.4B.2 `347ac15460654a6bd573f8b371d476d0c25de230`  
**Base branch:** `nc/nc-3b-4b-2-shar-eh-data-serializer`  
**Target:** independently verify the final AMD64 PE image, .pdata, .xdata, HandlerRVA and SHAR_EH_DATA_V1 payloads.

## Objective

B3 adds a genuinely separate implementation of the PE and scope-data verifier. It reads the emitted DLL's bytes directly with Python's standard library. It does not import, dot-source, invoke, or share code with the B2 PowerShell serializer/parser, B2 linker parser, or B1 PE verifier.

The independent verifier must establish that the final linked PE—not merely the source JSON or sidecar—contains the exact metadata described by the B2 manifests and source maps.

## Independent parse boundary

The verifier independently parses:

1. DOS/PE headers, PE32+ optional header, AMD64 machine type, section table and data directories.
2. The exception directory and every 12-byte RUNTIME_FUNCTION entry in .pdata.
3. Version-1 UNWIND_INFO header, EH/UH flag mask, CountOfCodes, even-slot padding, HandlerRVA position and same-image executable target.
4. The fixed 32-byte SHAR_EH_DATA_V1 header and every 32-byte scope entry directly from the final .xdata bytes.
5. Link-map v3, manifest v3, sidecar record offsets/digests, ownership ledger, handler map and scope map.

It cross-checks .pdata BeginAddress/EndAddress/UnwindData against manifest and link-map records; verifies HandlerRVA is the exact owned function entry; compares the full PE .xdata record against the sidecar; validates owner RVAs, scope bounds, parent graph, sibling order, kinds, reserved flags, filters and cleanup constraints; and requires all records to consume the complete .xdata virtual extent without overlaps or trailing bytes.

The PE section protection contract is also rechecked: .text is readable/executable/non-writable, while .pdata and .xdata are readable initialized data that are non-writable and non-executable.

## Independent implementation requirements

- Standard-library-only Python parser. No third-party PE parser.
- No import of `Stage0/NC3B4B2HandlerData.ps1` or `Read-SHAR-EH-DATA-V1`.
- No invocation of `Tools/NC3B3BUnwindInfoVerify.ps1` or `Tools/SharnouPEVerify.ps1` as the basis of the result.
- No serializer-generated parsed scope object is treated as independent evidence. Raw bytes are decoded from the final image.
- Link-map, manifest, ledger, scope map and handler map are inputs for cross-checking; none substitutes for parsing .pdata/.xdata.

## Adversarial mutation coverage

The verifier tests malformed HandlerData and complete-image mutations, including bad magic/version/header sizes, total size/count overflow, nonzero reserved fields, out-of-owner protected intervals, empty or out-of-.text handler intervals, invalid filter RVAs, unsupported kinds/flags, invalid parent indices, non-containing parents, wrong lexical depth, duplicate sibling order, cleanup filters, HandlerRVA redirected outside .text, and .pdata range corruption.

Every mutation must be rejected by the independent verifier. A mutation that merely causes a comparison with the original manifest/sidecar to fail is not sufficient for the scope-structure tests: the raw HandlerData parser must independently reject invalid structure.

## Workflow and evidence

The exact-head Windows workflow first regenerates the B2 compiler/PE fixtures, runs B3 against the resulting image, then reruns the qualified B1/B2/schema gates and all inherited NC.3B.3F and frozen regression gates. The B3 report binds source_commit and workflow_commit to the exact checked-out SHA and records the count of RUNTIME_FUNCTION entries, HandlerData records, scopes and mutation rejections.

Acceptance requires both Windows push and pull-request runs on the same exact head to succeed, zero failures/skips, a valid B3 evidence report, and independent inspection of the uploaded artifact. B3 acceptance is not inferred from B2's serializer or parser pass.

## Explicit non-goals

B3 does not execute an exception handler, invoke RtlVirtualUnwind, run a filter, transfer to a catch, perform cleanup, or enable native exception dispatch. The handler/filter/cleanup code targets in the test fixture remain ordinary owned code entries used only for RVA and metadata verification. `native_dispatch_enabled` remains false.

B3 acceptance authorizes only independent static/raw-PE metadata verification. It does not authorize B4.4 OS unwind qualification or any 4C dispatch milestone, merge, release, default-branch promotion, CPUID, or XGETBV.
