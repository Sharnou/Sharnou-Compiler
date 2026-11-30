# CA-4.2 — PE entrypoint / unwind-function binding repair

**Date:** 2026-11-30  
**Campaign:** CA-2026-11-30 compiler integrity audit  
**Repair branch:** `devagent-ca4-entrypoint-unwind-fix-20261130`  
**Audit evidence:** CA-4.1 pre-fix Windows run [46415337556](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46415337556), artifact [15376410975](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46415337556/artifacts/15376410975)  
**Tracking issue:** [#90 — Verify PE entrypoint against generated unwind-function entry](https://github.com/Sharnou/Sharnou-Compiler/issues/90)

## 1. Confirmed pre-fix defect

CA-4.1 compiled a clean Stage0 PE, confirmed the unchanged verifier accepted it, and then created two independent byte mutations. In both cases it updated the relocation-backed `.rdata` ImageBase+EntryRVA anchor, so the verifier could not reject the image simply because the anchor was stale.

Pre-fix audit ZIP SHA-256: `0562c2d8994c3d4ebdfc3f991bd381bc8faf57f03cb3c13eee089812e10b28fc`.

Clean baseline:
- 7,680 bytes.
- SHA-256 `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`.
- Entry RVA `0x1000`.
- First and only managed RUNTIME_FUNCTION range `[0x1000,0x13C2)`.
- Stack-probe helper RVA `0x13C2`, exactly the exclusive end of the last managed function, executable .text and intentionally a leaf with no .pdata record.

Two malformed entrypoint mutations were accepted:
1. `EntryPoint-Skips-PushRbp`: entry RVA `0x1001`, skipping the first one-byte PUSH RBP while retaining the original function's UNWIND_INFO. SHA-256 `35b07f52d4657e01c359c1eadd250da9fdc0fa749aa042236f5ca1c9124be019`.
2. `EntryPoint-Targets-UnwindUnlisted-ProbeHelper`: entry RVA `0x13C2`, the private stack-probe leaf helper without a managed runtime-function record. SHA-256 `a56a309097f59cf4b209233ddbd8b6ea42ebfa0e385314c7a9b27245f83885a0`.

The two mutant files differed from the baseline only at AddressOfEntryPoint (4 bytes) and the relocation-backed .rdata anchor (8 bytes). This is a reproducible PE-verifier coverage gap, not a compiler-emission bug and not a failure of the frozen M1-M6 tests.

## 2. Stage0 image contract

The current Stage0 linker emits:
- `__entry` first in .text;
- the main-function stack frame and its UNWIND_INFO;
- subsequent user functions in deterministic order;
- private leaf helpers after the managed function ranges.

It adds the `__entry` runtime-function record first in the sorted .pdata table. The stack-probe helper begins at the exclusive end of the last managed runtime function and intentionally has no .pdata row because it is a true leaf that preserves nonvolatile registers and does not allocate a frame.

For this Stage0 image format, the image entrypoint must therefore be exactly the BeginAddress in the first RUNTIME_FUNCTION record. It is not sufficient that the entry RVA merely points somewhere inside executable .text.

This check is scoped to the repository's fixed Stage0 PE contract. It is not a general-purpose verifier rule for arbitrary third-party PE files with unrelated entry conventions.

## 3. Repair

`Tools/SharnouPEVerify.ps1` now reads the first RUNTIME_FUNCTION.BeginAddress from the already bounded, file-backed .pdata table and requires exact equality with AddressOfEntryPoint. It fails closed with:

```
Entry point does not match the first RUNTIME_FUNCTION.BeginAddress.
```

The new check runs after the exception directory is proven to span the complete .pdata table and before individual runtime-function / UNWIND_INFO parsing continues. It does not change compiler output, the unwind encoder, the linker, imports, relocations, or the frozen E.3.2 source/tests.

## 4. Post-fix regression

The existing Windows PowerShell 5.1 mutation harness has an explicit `-RequireRejection` mode. In post-fix mode it:
- builds a fresh compiler-generated PE and requires the unchanged verifier to accept it;
- reproduces both independent CA-4.1 mutants from the same immutable baseline;
- checks each mutation is rejected;
- checks both rejections carry the exact stable diagnostic above;
- records the generated baseline, mutant bytes/hashes, expected and observed diagnostics, source hashes and mode in `Build/CA4EntryPointAudit/ca4-1-entrypoint-unwind-audit.v1.json`.

The pre-fix audit behavior remains the default when the switch is absent. This preserves the historical reproduction workflow and keeps pre-fix observations separate from post-fix evidence.

Acceptance requires the clean PE to pass, both mutated PEs to fail with the exact expected diagnostic, the full exact-head Windows workflow to pass, and the frozen E.3.2 five-suite reference to rerun unchanged at exactly 83 executed, 83 passed, zero failed, zero skipped. The original unmodified compiler replay must remain preserved at 79 executed / 36 passed / 43 failed / 0 skipped.

## 5. Isolation and disposition

- No changes to the Stage0 compiler generator source.
- No changes to the E.3.2 Fix1 source, frozen archive, sidecar, five original test drivers or E.3.2 evidence artifact.
- No weakening of unrelated PE verifier checks.
- The repair is a separate CA-4.2 candidate; CA-4.1 remains the pre-fix reproduction record.
- No default-branch change, baseline promotion, merge or release is authorized by this work.

## Exact-head Windows qualification — PASS

Workflow [46426176499](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46426176499) completed SUCCESS on exact code head `67e0609098a79e7e78db2f62a403ca63d1751b28`. The CA-4.2 mutation step and all inherited regression steps passed, including CA-2.2, H.4.0-B/C/D, E.1/E.2, E.3.1 capture, the historical replay, the isolated E.3.2 Fix1 replay and final evidence gate.

CA-4.2 artifact [15382625228](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46426176499/artifacts/15382625228): 5,494 bytes; ZIP SHA-256 `659e555bd205458bd4e94a236c35a65131ab5e2267d196908e1d760ba90024a6`; report SHA-256 `fb14518e23af0d84b9f1589603e6f2341b74b777afc69580542fd8b54150f053`. Clean baseline accepted; two malformed mutations rejected; zero accepted; seven assertions passed. Both rejections contain the required PE verifier diagnostic.

The same exact-head run preserved the E.3.2 frozen reference: artifact [15380958350](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46426176499/artifacts/15380958350), 120,752 bytes, SHA-256 `34e9b0033843a77f7d31a0c8a18035f42acc6064e0d3100d69672d1949928c4e`, exactly 83/83. Original unmodified replay artifact #15381377348 preserves 79 executed / 36 passed / 43 failed / 0 skipped.

**Disposition:** CA-4.2 targeted repair is WINDOWS-QUALIFIED on this isolated branch. PR #92 remains OPEN / DRAFT / UNMERGED. No baseline promotion, default-branch change or release is authorized.