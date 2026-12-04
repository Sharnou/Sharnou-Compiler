# NC.3B.6 — CPUID Capability Adapter GO/NO-GO Review and Separate-Authorization Gate

**Status:** DECISION CONTRACT / NOT REVIEWED / NOT AUTHORIZED  
**Parent:** NC.3B.5 execution-disabled emitter fixture  
**Execution:** CPUID and XGETBV MUST REMAIN UNEXECUTED in NC.3B.6.

## 1. Objective

Produce an evidence-bound GO / NO-GO / BLOCKED decision for a future, narrowly scoped CPUID runtime experiment. This milestone reviews predecessor evidence and implementation artifacts; it does not execute the instruction, enable a production export, change imports, or authorize hardware probing.

A GO result means only that the evidence is sufficient to *consider* a separate runtime experiment. It is not the runtime-execution authorization itself.

## 2. Mandatory predecessor gates

Every gate must be tied to a full, exact 40-character source commit and a retained Windows evidence artifact.

| Gate | Mandatory evidence |
|---|---|
| NC.3B.3F | Aggregate `PASS_UNWIND_QUALIFIED`; all NC.3B.3A–3E evidence present on exact head |
| NC.3B.4 | Frozen request/result ABI v1; deterministic fake backend tests; exact 8-byte/16-byte contract; no CPUID/XGETBV in fake backend |
| NC.3B.5 | Execution-disabled fixture emitted as non-executable data; independent byte decoder PASS; RBX capture-before-restore statically verified; zero runtime invocations |
| PE/import invariants | No new DLL/API imports; no Windows system DLL payload; original EXE/DLL import/export/relocation profiles preserved |
| ABI/state preservation | Windows x64 nonvolatile register preservation, String pointer/length ABI and caller-sentinel tests all pass |
| Provenance | Compiler, test, workflow, schema and fixture hashes bound to the same exact candidate lineage |

A source-only statement, a test skipped by a workflow, or an artifact from a different source head cannot satisfy a gate.

## 3. Review of the proposed runtime experiment

The proposed later experiment is restricted to the explicit query set declared in the NC.3B.7 plan. It must:
- execute only a single explicitly selected CPUID leaf/subleaf per invocation;
- read the exact NC.3B.4 request format;
- stage the four 32-bit outputs without signed conversion;
- capture EBX before restoring the caller's RBX;
- serialize EAX/EBX/ECX/EDX in wire-ABI order;
- return a separate int32 status;
- use no new DLL/API imports or copied Windows DLLs;
- retain no caller pointers after return;
- produce a bounded report with raw register bits, source/build identity and test result;
- avoid collecting unrelated hardware, device, user or machine-identifying information.

Any expansion to additional leaves, XGETBV, per-core probing, repeated enumeration, persistent hardware profiles, or Engine exposure requires a separately reviewed scope change.

## 4. Decision values

| Decision | Meaning |
|---|---|
| `GO_FOR_SEPARATE_AUTHORIZATION` | All mandatory evidence gates passed; a separate explicit authorization may be requested for NC.3B.7. No execution is authorized by this record. |
| `NO_GO` | A verified predecessor implementation or invariant failed, evidence contradicts itself, or the requested adapter violates scope. |
| `BLOCKED_MISSING_EVIDENCE` | One or more reports, exact-head bindings, artifact hashes, independent reviews or regression results are missing/skipped. |

There is no automatic transition from GO to execution. A separate, subsequent user instruction must explicitly authorize the defined runtime experiment and identify the exact candidate head. Absence of that instruction means execution remains disabled.

## 5. Hard rejection conditions

Return NO_GO or BLOCKED, never GO, if any of the following occurs:
- NC.3B.3F is not `PASS_UNWIND_QUALIFIED`.
- NC.3B.4 is not frozen or its fake-backend test uses real CPUID/XGETBV.
- NC.3B.5 fixture is executable, referenced by PE code/export/runtime table, or has any runtime invocation.
- EBX output is captured after caller RBX restoration.
- caller RBX or any other Windows x64 nonvolatile register is not preserved.
- response bytes are modified on a returned validation failure.
- pointer arithmetic, overlap, exact-length or buffer lifetime checks are missing.
- a test skips a mandatory case or cannot prove exact source-head identity.
- a new OS/DLL/API import is present or PE legacy bindings drift.
- the candidate source/test/workflow/schema/evidence digests disagree.
- evidence requires third-party binaries or vendor permission contrary to the approved dependency/provenance policy.

## 6. Independent review and evidence

The review implementation must independently:
1. Read the NC.3B.3F machine decision and validate it against its schema.
2. Read the NC.3B.4 exact-head wire-ABI evidence and inspect the synthetic test results.
3. Read the NC.3B.5 fixture evidence, independently decode the raw sidecar bytes, and verify zero execution.
4. Reconcile PE import/export/relocation inventories and the exact source lineage.
5. Reconcile all frozen regression counts and zero-skipped requirements.
6. Emit a signed-by-hash decision bundle with per-file SHA-256, deterministic ordering, and explicit missing/failure reasons.

Minimum review assertions: 25 uniquely named checks, zero skips. The review must not call CPUID/XGETBV and must not execute the fixture.

## 7. Output contract

Emit `nc3b6-cpuid-go-no-go-decision.json` with:
- exact source commit and predecessor commits;
- predecessor gate states and evidence digests;
- ABI freeze status and fake-backend results;
- fixture decode results and `runtime_invocations=0`;
- RBX preservation and no-new-import results;
- frozen regression matrix;
- decision value and explicit list of blockers;
- `execution_authorized=false`;
- `cpuid_executed=false`;
- `xgetbv_executed=false`.

The decision JSON schema is `Schemas/NC3B/CPUID-GO-NO-GO-Decision-v1.schema.json`.

## 8. Explicit authorization boundary

NC.3B.6 is a review gate only. A GO decision does not start NC.3B.7. A runtime experiment requires a separate explicit user authorization after inspection of the GO evidence, tied to the exact proposed source commit and the precise scope. That authorization cannot be inferred from acceptance of this PR or from the words GO / PASS inside a generated report.

No instruction is executed, no production hardware profile is collected, and no Sharnou Engine API is enabled by NC.3B.6.

**Disposition:** review contract only. Keep OPEN / DRAFT / UNMERGED.