# CA-4.1 - PE entry-point and unwind consistency audit

**Date:** 2026-11-30  
**Campaign:** CA-2026-11-30 compiler integrity audit  
**Tracking issue:** CA-4.1 entry-point and runtime-function relationship (issue creation pending)  
**Audit branch:** `devagent-ca4-entrypoint-unwind-audit-20261130`  
**Parent candidate:** CA-2.2 isolated frontend-depth candidate PR #89  
**Scope:** Windows mutation-only observation. No compiler or verifier repair is included.

## 1. Frozen reference and boundary

The E.3.2 Fix1 candidate is the frozen regression reference. Its original five M1-M6 suite drivers, archive, embedded sidecar, archived verifier, candidate artifact and historical replay must not be modified.

The current CA-2.2 parent workflow [46405082448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448) passed 13/13 frontend depth tests and reran E.3.2 at 83/83. The original unmodified historical replay remained 79 executed, 36 passed, 43 failed, zero skipped.

CA-4.1 adds a separate PE verifier mutation observation. It must not change E.3.2 source, fixtures or results.

## 2. Static hypothesis - not yet a confirmed defect

The unchanged `Tools/SharnouPEVerify.ps1`:
- reads AddressOfEntryPoint from the PE32+ optional header;
- requires that RVA to lie inside the executable `.text` range;
- validates that the exception directory spans the `.pdata` RUNTIME_FUNCTION table;
- validates each runtime function's `.text` range, ordering and corresponding `.xdata` UNWIND_INFO;
- validates generated prologue bytes and the private stack-probe helper;
- verifies the relocation-backed `.rdata` anchor equals ImageBase + AddressOfEntryPoint.

The current source path does not appear to require AddressOfEntryPoint to equal the first generated RUNTIME_FUNCTION.BeginAddress or to be at a valid prologue entry state. This is only a source-review hypothesis. PE entry points may legally be arbitrary code addresses; the audit therefore tests two narrowly defined mutations whose runtime-function/prologue relationship is demonstrably inconsistent:

1. **EntryPoint-Skips-PushRbp:** set AddressOfEntryPoint to first RUNTIME_FUNCTION.BeginAddress + 1. The generated prologue begins with a one-byte `PUSH RBP`; the mutated entry skips it, while the original UNWIND_INFO still describes that push as part of the function prologue.
2. **EntryPoint-Targets-UnwindUnlisted-ProbeHelper:** set AddressOfEntryPoint to the private stack-probe helper target. The helper lies inside executable `.text` but after the final managed RUNTIME_FUNCTION range. It has no corresponding managed runtime-function entry.

Both mutations also update the relocation-backed `.rdata` ImageBase + EntryRVA anchor, so the verifier cannot reject them merely because the anchor became stale. The mutation corpus starts from a fresh compiler-generated baseline accepted by the unchanged verifier.

## 3. Windows audit harness

`Tests/PEVerifier/Test-EntryPointUnwindConsistencyAudit.ps1`:
- builds a fresh PE from `Examples/ControlFlow/ComparisonPrecedence.sharnou`;
- requires the unchanged PE verifier to accept the baseline before mutation;
- independently parses PE32+ headers, sections, AddressOfEntryPoint, the complete `.pdata` table and the first function's stack-probe CALL rel32 target;
- proves the unmutated entry equals the first runtime-function begin and derives the private helper target from the actual machine bytes;
- produces two independent byte-for-byte copies of the baseline and changes only AddressOfEntryPoint plus its relocation-backed `.rdata` anchor;
- runs the unchanged verifier on each mutated PE;
- retains the baseline/mutated PE files, hashes, byte lengths, target RVAs and verifier accept/reject observations in `Build/CA4EntryPointAudit/ca4-1-entrypoint-unwind-audit.v1.json`.

The audit exits successfully when the baseline is accepted and both mutation executions complete. It reports `ENTRYPOINT_UNWIND_CONSISTENCY_GAP_CONFIRMED` if at least one mutation is accepted, or `NO_ENTRYPOINT_UNWIND_GAP_REPRODUCED` if both are rejected. The audit does not patch or weaken the verifier, and does not presume the hypothesis is true.

## 4. Exact-head Windows pre-fix observations

CA-4.1's mutation step passed on Windows PowerShell 5.1 in run [46415337556](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46415337556), source head `0066bf14ba0596de236cad8c6b8578d8a7cc03e1`. The audit report is artifact [15376410975](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46415337556/artifacts/15376410975), 5,418 bytes, ZIP SHA-256:

```
0562c2d8994c3d4ebdfc3f991bd381bc8faf57f03cb3c13eee089812e10b28fc
```

The JSON reports:
- Clean compiler-generated PE: 7,680 bytes, SHA-256 `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`, accepted by unchanged verifier.
- One managed runtime function: `[0x1000,0x13C2)`; its UNWIND_INFO describes the generated prologue.
- Private leaf stack-probe helper begins at RVA `0x13C2`, exactly the exclusive EndAddress of the final managed function. It is within executable .text and has no .pdata row, as intended for this leaf helper.
- Two independent mutations were generated and both were accepted by the unchanged verifier: entry RVA `0x1001` (skip PUSH RBP) and entry RVA `0x13C2` (target private stack-probe helper). Each mutation updated the relocation-backed .rdata anchor to ImageBase + mutated EntryRVA.
- Accepted mutation hashes: `35b07f52d4657e01c359c1eadd250da9fdc0fa749aa042236f5ca1c9124be019` and `a56a309097f59cf4b209233ddbd8b6ea42ebfa0e385314c7a9b27245f83885a0`.
- The independent post-download byte comparison confirmed that each mutated PE differs from Baseline.exe only at the four-byte AddressOfEntryPoint field and the eight-byte .rdata anchor. No other PE bytes changed.

**Disposition:** `ENTRYPOINT_UNWIND_CONSISTENCY_GAP_CONFIRMED` (2/2 malformed entrypoint mutations accepted). This confirms a verifier coverage gap under the Stage0 generated-image contract; it is not a compiler code-generation defect and no verifier repair has been applied in this audit branch.

The first two Windows attempts failed before recording mutation observations because the audit harness used an inclusive comparison for the final `RUNTIME_FUNCTION.EndAddress`. The format uses an exclusive end. The test-only boundary check and its positive assertion were corrected; the successful 2/2 observations above were recorded only after that correction.

Tracking issue: [#90 — CA-4.1 entrypoint/unwind consistency](https://github.com/Sharnou/Sharnou-Compiler/issues/90).

## 4. Interpretation and follow-up gate

If the verifier accepts either mutation, review the exact generated bytes, mutation hash and verifier output before declaring a finding. A separate CA-4.2 fix candidate may then require:
- AddressOfEntryPoint to equal a valid runtime-function BeginAddress for the compiler's current generated entry-function contract;
- the entry function's unwind record and prologue bytes to match its actual start state;
- no entry target into a private helper or instruction interior that lacks the applicable unwind state;
- negative mutations for start+1, end-of-function, helper, unmapped RVA and stale relocation anchor;
- unchanged valid compiler-generated executables to continue passing.

If the verifier rejects both mutations, record the actual diagnostic and do not create a code repair from the static hypothesis. Continue CA-4 with independent relocation arithmetic, section/image-size, `.pdata`/ `.xdata` boundary, unwind slot/padding and overlap mutations.

## 5. Acceptance and scope

CA-4.1 acceptance requires:
1. Windows PowerShell 5.1 compiles a clean fresh baseline and the unchanged verifier accepts it.
2. Both independent entry-point mutations are written and hashed.
3. The unchanged verifier's actual result and diagnostic are recorded for each mutation.
4. The report states a confirmed gap only when a malformed mutation was actually accepted.
5. Source, verifier, baseline, mutations, workflow commit and artifact hashes are retained.
6. The same exact-head full workflow reruns the frozen E.3.2 83/83 reference and preserves the historical 79/83 original replay.

No verifier/compiler repair, baseline replacement, default-branch modification, merge or release is part of CA-4.1. The audit is incomplete until the remaining CA-4 mutation categories and CA-6 cross-component provenance are independently tested.

**Current status:** PRE-FIX WINDOWS MUTATION OBSERVATION PASS; 2/2 malformed entrypoint mutations accepted by the unchanged verifier. Full exact-head workflow and frozen 83/83 replay are still running; no verifier/compiler repair is included.
