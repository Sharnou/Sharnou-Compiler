# H.4.0-E.2 Repair Package and H.4.0-F Qualification Plan

**Base commit:** `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`  
**Repair branch:** `devagent-h4-e2-archive-replay-20261215`  
**Execution target:** 64-bit Windows PowerShell 5.1 on `windows-2025`  
**Scope:** provenance, isolated source replay, evidence binding and ABI/import reconciliation only. No new compiler instruction, ABI type, runtime DLL import, network capability, service, process authority or release authority is introduced.

## 1. Execution boundary

The repair branch is based directly on H.4-E. It does not merge or transplant PR #122. Earlier H.4 B/C/D evidence remains historical until the new exact-head workflow reruns it on this branch's resulting commit.

A green workflow is not a milestone acceptance by itself. The final decision requires inspecting exact-head job logs and downloaded evidence artifacts, including per-suite output, exit codes, manifests and file hashes.

## 2. Immutable evidence inputs

| Input | Size | SHA-256 |
|---|---:|---|
| Original M1-M6 archive | 95,939 bytes | `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` |
| Original embedded M1-M6 sidecar | 12,820 bytes | `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9` |
| R25-R4 archive | 1,526,590 bytes | `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274` |
| Independent M6 Fix1 patch archive | 58,124 bytes | `fee8acc9ded464c86a831758cafa91bcd466dbeda7c8c64412e63795a24d2e4a` |

The original M1-M6 archive contains `Sharnou-Compiler-Milestone6/SHA256SUMS.txt` (125 records). The prior independent byte-level audit found all 125 records matched. The R25-R4 and M1-M6 comparison is already independently classified `DIFFERENT`: 126 M1-M6 files, 611 R25-R4 files, 111 byte-identical common files, 15 changed common paths, zero M1-M6-only paths and 485 R25-R4-only paths. The Windows E.2 run must reproduce this result itself; the previous local audit is corroborating evidence, not a substitute.

The original historical M6 compiler and verifier are separately pinned:
- compiler: `ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9`
- verifier: `613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80`

The independent Fix1 candidate pins are:
- patch archive: `fee8acc9ded464c86a831758cafa91bcd466dbeda7c8c64412e63795a24d2e4a`
- patch sidecar: `3494274ac015143fe6a2f988dcbd7fddb1b34182ac6ad2a227996c85e1e240c3`
- Fix1 compiler: `7397fe42364b9cfb7e573e62dcab142b9272f3064ab77925e24b98658f222e8e`
- Fix1 verifier: `95e147306c3ab3fed02cfcbfe8eeefb38487ec63c875ad45a405e2e5b6c59d12`

The archive identities and member hashes above are source pins, not acceptance of the Fix1 runtime replay. The historical M6 import-table failure remains `FAILED` and is immutable.

## 3. E.2.1 - immutable evidence-package intake

`Acquire-H4E2EvidencePackage.ps1` downloads the fixed evidence attachment:

https://github.com/user-attachments/files/35580025/H4.0-E-Archive-Evidence-Package-20261129.zip

The intake contract requires:
- exact outer package size 1,639,853 bytes and SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6` before ZIP parsing;
- HTTPS-only, at most one redirect from `github.com` to `objects.githubusercontent.com`, no credentials and no proxy;
- exactly ten named files, no duplicate or case-colliding paths, no traversal, rooted path, symlink or reparse member;
- member-specific length bounds, aggregate expansion cap and compression-ratio cap;
- exact nested M1-M6/R25-R4 size and SHA pins, exact inner-manifest binding, and byte identity between the loose sidecar and the M1-M6 embedded sidecar.

The script does not execute or extract any archive-contained program. The resulting `package-intake.v1.json` records only facts observed by the Windows intake process. The workflow uploads intake output even when later E.2 gates fail.

## 4. E.2.2 - real archive provenance and comparison

`Run-H4BaselineProvenance.ps1` is executed under 64-bit Windows PowerShell 5.1 against the nested exact archives. It must independently:
1. hash and size-check both raw archives;
2. verify the original internal sidecar and all 125 member hashes;
3. generate complete deterministic member inventories;
4. compare normalized paths without modifying source names or bytes;
5. emit the complete changed-path report and `DIFFERENT` counts recorded in Section 2.

The raw stdout/stderr, exit code, inventories and comparison JSON are retained as workflow artifacts. The result is not accepted from parser checks or synthetic fixtures.

## 5. E.2.3 - pristine M1-M6 83-case replay against H.4

`Replay-M1M6-83Cases.ps1` re-audits the original archive and embedded sidecar before copying any members. It extracts only allow-listed source/test text files into a fresh temporary workspace and verifies every extracted file against the audited inventory. No executable, DLL or driver stored in the archive is launched.

The preserved source tree and the H.4 replay workspace are separate. The original archived compiler and verifier are hash-identified but not executed. The H.4 candidate compiler, PE verifier, Win64 ABI and OS-unwind modules, and compiler-owned native ABI manifest are staged into the H.4 workspace by exact repository path. The recorded compiler/verifier/module/manifest hashes bind the test output to the commit being tested.

The Stage 2 compatibility rule is isolated: the frozen negative `if` fixture remains byte-identical in the source snapshot; a separately hashed temporary adapter removes only the obsolete negative-case row and adds that same fixture as a positive Stage 7A case. No archive member or source test is rewritten.

The frozen PE-verifier test also requires `Build\\Hello.exe`. The first exact-head run exposed that missing prerequisite after Stage 2 (25/25) and Stage 4 (20/20) passed. The repaired runner now compiles only the frozen `Examples/Hello.sharnou` fixture with the H.4 candidate compiler, verifies the output with the H.4 candidate PE verifier, and records both tool hashes plus the resulting PE size/SHA-256 in `PEVerifier-prerequisite.v1.json` before invoking the original four-case PE-verifier suite. It does not execute the generated Hello program or any executable from the archive.

Each of the five suites runs as a separate checked Windows PowerShell process:

| Suite | Cases |
|---|---:|
| Stage 2 | 25 |
| Stage 4 | 20 |
| PE verifier | 4 |
| Stage 5 | 25 |
| Stage 6 | 9 |
| **Total** | **83** |

Acceptance requires exactly 83 executed, 83 passed, zero failed and zero skipped. Each suite's stdout, stderr and exit code, the aggregate JSON record, original sidecar verification, test-script hashes and adapter hashes must be inspected.

## 6. E.2.4 - separate Fix1 candidate preservation and source reconstruction

The Fix1 candidate is not folded into H.4, and it cannot replace the original M6 historical result.

The repair branch carries the separate `H4M1M6ImportFix1.psm1` transformation module and its Windows PowerShell test suite. The Windows workflow:
- verifies the same pristine M1-M6 archive and sidecar first;
- checks the original M6 compiler and verifier hashes;
- runs the independent Fix1 layout/transformation synthetic matrix;
- reconstructs a separate candidate compiler from the pristine original compiler and requires the reconstructed SHA-256 to equal the pinned Fix1 compiler hash;
- confirms the pristine historical compiler/verifier files remain unchanged;
- records the Fix1 patch archive and verifier hashes as separate source pins.

This step is **source reconstruction and contract testing only**. The Fix1 verifier bytes are not embedded in the repair branch at this stage, and the independent patch archive's bytes are not staged into the Windows job. Therefore, it must not be described as a Fix1 83-case runtime replay or a full Fix1 archive re-verification. `M6-Fix1-Source-Reconstruction.v1.json` explicitly keeps the Fix1 runtime replay `NOT_RUN` and the verifier byte reconstruction `DEFERRED`.

The previously retained Fix1 83/83 transcript remains supplementary. It lacks full compiler/verifier-to-result, runner-hash and literal-invocation binding. A new independent Fix1 runtime replay remains a separate future gate once the exact Fix1 verifier bytes and package runner are made available as immutable Windows inputs.

**Historical disposition:** original M6 import-table gate `FAILED`. It is never edited, replaced or relabelled by Fix1.

## 7. E.2.5 - exact-head evidence inspection

After the workflow completes, inspect:
- exact branch head SHA and workflow run/job identity;
- every H.1/H.2/H.3, GFX regression and H.4 B/C/D.1-D.5 step;
- E.1 synthetic archive auditor;
- outer-package intake record and nested byte identities;
- real archive inventories, sidecar report and complete comparison;
- every M1-M6 suite log plus aggregate 83-case JSON;
- Fix1 transformation assertions, reconstructed compiler digest and explicit replay-deferred record;
- artifact file list, member lengths and SHA-256 values.

A workflow summary badge is insufficient. Any failure results in `REVISE`; missing evidence results in `DEFER`. A code/runner change produces a new commit and requires the complete matrix to run again on that exact head.

## 8. H.4.0-F - final ABI/foundation reconciliation

F begins only after E.2.1-E.2.3 have passed exact-head Windows execution and the raw outputs have been inspected. The separate Fix1 candidate state must be represented accurately; its missing runtime replay remains an explicit deferred item, not an inferred pass.

F consumes the following on one exact Windows-tested commit:

1. **Source and artifact ledger:** compiler, ABI module, unwind module, ABI manifest, PE verifier, test harnesses and all fixture hashes.
2. **Win64 call ABI:** ordered positional arguments in RCX/RDX/R8/R9, stack argument offsets, 32-byte home space, 16-byte call-site alignment, signed/zero extension, return width and declared unsupported types.
3. **Manifest authority:** enforce that every import's module belongs to the top-level module allow-list; reject unknown, duplicate or unowned DLL/API pairs and callbacks outside the explicit contract.
4. **PE import closure:** verify import descriptor bounds/terminator, name lookup table and IAT ranges, lookup/IAT thunk equality, exact module/API ownership, duplicate/extra imports, and source-reference-to-import consistency. A fixed inventory check alone does not establish "all and only referenced imports".
5. **Windows OS unwind:** revalidate D.1-D.5 on the same commit, preserving the selected SDK's eight-slot `RtlVirtualUnwind` call contract and real caller-state recovery evidence.
6. **Coverage limits:** retain compile-only D3D11 evidence as compile/PE verification only; do not call it a GPU runtime test. Do not generalize planner-only 8/16-bit classifications to native runtime support without live native test oracles.
7. **Baselines and failure history:** include E.2 M1-M6 archive provenance, R25-R4 `DIFFERENT` classification, original M1-M6 replay, historical M6 import-table failure, and Fix1 candidate source reconstruction plus its explicit unqualified runtime status.
8. **Inherited regressions:** all required B/C/D and E tests pass on the identical exact commit; stale workflow runs from other SHAs are not admissible.

### F sub-gates

| Gate | Deliverable | Acceptance evidence |
|---|---|---|
| F.1 | Source/ABI/test inventory | all exact source, manifest, verifier, fixture and runner hashes tied to one SHA |
| F.2 | Manifest and PE import authority closure | adversarial negatives plus real PE parse/runtime checks for all ownership and thunk relationships |
| F.3 | Same-head Windows matrix | B/C/D.1-D.5, inherited regressions and E.2 evidence steps green on one SHA |
| F.4 | Final independent reconciliation | raw artifacts reviewed; unsupported ABI classes and residual Fix1 limitations explicit; decision ACCEPT / REVISE / DEFER / EXCLUDE |

No H.4 ABI acceptance, merge or release is authorized by E.2 implementation or partial workflow success.

## 9. Next engineering milestones after F

| Milestone | Objective | Hard entry gate |
|---|---|---|
| G.1 - Native ABI width expansion | add any new scalar widths or return classes only with actual native runtime oracles, independent PE inspection and explicit signature semantics | F accepted; per-width argument and return probes specified |
| G.2 - Import closure hardening | enforce descriptor/module/API ownership and exact reference-to-import accounting as compiler/verifier invariants | F.2 accepted; no new import families |
| G.3 - Graphics ABI runtime qualification | execute D3D11/DXGI calls with device creation, HRESULT handling, resource lifetime and real frame/present verification | existing graphics interface contract accepted; exact runtime evidence, no compile-only substitution |
| G.4 - ABI compatibility and regression freeze | freeze the supported ABI subset, negative compatibility set, baseline provenance, Windows runner and reproducible evidence package | G.1-G.3 individually accepted, all raw Windows evidence inspected |

G.1 is not permission to widen the ABI pre-emptively. Unsupported forms stay rejected until their complete contracts and test oracles exist. G.3 is not permission to add arbitrary imports or callbacks. No broker, model command execution, service or release authority is introduced.

## 10. Current truthful disposition before Windows execution

| Item | Current state |
|---|---|
| M1-M6/R25-R4 archive identities and prior independent path/content audit | byte-level corroborating evidence available |
| Windows E.2 outer package intake | NOT RUN on repair branch |
| Windows real archive auditor | NOT RUN on repair branch |
| Windows H.4 candidate 83-case replay | NOT RUN |
| Windows Fix1 transform suite and source reconstruction | NOT RUN |
| independent Fix1 full runtime replay | DEFERRED; exact verifier/package runner byte intake not included in this branch |
| historical original M6 import-table gate | FAILED, preserved |
| H.4.0-F | NOT STARTED |
| overall H.4 ABI acceptance | DEFER |

No PR is opened, no merge is performed, and no default-branch content is changed by this plan.