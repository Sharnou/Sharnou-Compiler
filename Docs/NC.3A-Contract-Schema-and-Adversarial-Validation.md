# NC.3A — Contract Schema and Adversarial Validation

**Date:** 2026-12-04 (Africa/Cairo)  
**Status:** WINDOWS_CI_PASS_62_OF_62 — STATIC CONTRACT VALIDATION ONLY  
**Code/test/workflow qualification head:** `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`  
**Tracking:** [NC.3 issue #149](https://github.com/Sharnou/Sharnou-Compiler/issues/149)  
**Windows run:** [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150)  
**Job:** `145077993075`  
**Artifact:** [15847431149](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150/artifacts/15847431149) — 461 bytes; ZIP SHA-256 `8e12bafbcc8a4f72a0702bf0ebc06a77a684d6e3c1024322b84c357eeb4748ea`

## 1. Scope

NC.3A freezes the data contract for processor observation records and adds a dependency-free validator plus adversarial tests. It does not implement or execute processor instructions or Windows affinity APIs.

## 2. Files added

- `Schemas/NC3/processor-observation.schema.json` — closed-world JSON Schema 2020-12 model for CPUID requests/results, feature states, XGETBV state, affinity records and processor snapshots.
- `Tools/NC_3A/contract_validator.py` — standard-library-only JSON Schema subset evaluator, strict JSON loader and cross-record semantic validator.
- `Tests/NC_3A/test_contract_validator.py` — adversarial tests.
- `Tests/NC_3A/run_tests.py` — isolated runner and machine-readable qualification report.
- `.github/workflows/nc3a-processor-contract.yml` — exact-head Windows Actions validation workflow.

The machine-readable parent contract remains `Docs/NC.3-Processor-Observation-Contract.json`.

## 3. Enforced invariants

### CPUID
- Leaf EAX and subleaf ECX are unsigned 32-bit integers and are retained exactly.
- A request/result pair must preserve the exact leaf, subleaf and processor identity.
- Successful results require exactly EAX, EBX, ECX and EDX, each uint32.
- Non-success results cannot carry a register tuple.
- A genuine all-zero result is valid only when status is SUCCESS; it is not a surrogate for unsupported/unavailable.

### Feature states
- `CPUID_REPORTED` and `OS_USABLE` remain separate enumerations.
- `OS_USABLE=YES` is rejected unless `CPUID_REPORTED=YES`.
- Unknown state remains representable; the validator never upgrades unknown to usable.

### XGETBV / XCR0
- Successful XGETBV records require successful CPUID.1 and both XSAVE and OSXSAVE bits.
- Missing or unknown prerequisites force `NOT_ATTEMPTED`.
- A successful XGETBV result must include a uint64 XCR0 value.
- The schema preserves the exact uint64 numeric maximum; an initial JS-number serialization rounded this boundary and was corrected before final qualification.

### Affinity and processor snapshots
- A failed/unavailable affinity setup cannot claim any observation or target attribution and cannot claim restoration was attempted.
- Successful affinity setup requires a saved previous affinity and an explicit restoration outcome.
- Target attribution requires identity match before and after collection and a nonzero observation count.
- Snapshot topology-change flags must match the before/after topology.
- Expected processors must exactly cover the initial active processor groups.
- Missing-target and affinity-restore-failure summaries are recomputed and checked.
- Snapshot status is derived strictly: COMPLETE, PARTIAL or UNSTABLE.

### Parsing and policy
- Duplicate JSON properties and UTF-8 BOMs are rejected.
- Unknown properties are rejected by all record definitions.
- The user-PC policy is fail-closed: the only permitted download/install program is **Sharnou Engine.exe**. All other standalone programs, tools, installers, compilers, assemblers, linkers, packages, drivers and CPU utilities are prohibited on the user's PC.

## 4. Windows CI evidence

Final exact-head run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150):
- Windows Server 2025.
- Pre-provisioned Python 3.12.10 on the hosted CI runner.
- No `setup-python`, package installation, dependency restore or external toolchain bootstrap.
- **62 tests run, 62 passed, 0 failures, 0 errors, 0 skipped.**
- Contract policy errors: 0.
- Exact source head: `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`.
- Qualification: `WINDOWS_CI_PASS_STATIC_CONTRACT_VALIDATION_ONLY`.

A first run [47343490231](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343490231) exposed one failing upper-bound test: JavaScript had rounded the uint64 schema maximum during schema generation. The value was corrected as an exact decimal JSON integer. Intermediate run [47343711856](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343711856) passed 58/58; final head with four additional strict-boundary/JSON tests passed 62/62. The failure is retained as a documented correction, not hidden.

## 5. User-PC delivery/install rule

The only program the user may download and install on their PC is **Sharnou Engine.exe**. NC.3A does not require Python, a third-party tool, a compiler package, a standalone test runner, a driver, or any external utility on that PC. Python 3.12.10 was already provisioned on the disposable GitHub-hosted Windows CI runner; it was not installed on the user's PC.

## 6. Explicit non-claims

- No CPUID instruction executed.
- No XGETBV instruction executed and no XCR0 read.
- No processor affinity was set or restored.
- No CPU identity or hardware profile was collected.
- No C++ source/wrapper, CMake file, or AOCL dependency was added.
- No external program was downloaded/installed on the user's PC.
- No external source or dataset was copied; REA remains mandatory before any future copy/adaptation/redistribution.
- NC.3B native CPUID implementation is not started or authorized by this test pass.
- This does not qualify a native Sharnou executable, compiler import table, runtime API, CPU compatibility or processor topology implementation.

## 7. Preserved Reverse Engineering boundaries

E.3.6.5 source admission remains blocked; E.3.6.6 remains blocked; E.3.6.7 remains 0 / NOT_FROZEN; Decoder A/B remain NOT AUTHORIZED under the normative milestone; DPRB remains NOT RUN; E.3.6.11 remains NOT COMPLETE. AOCL SimNow remains quarantined. No AMD/Intel vendor contact occurred.

PR #128 was not modified or merged. NC.3A is on its own branch, based on the prior PR #128 head, so this milestone can be reviewed independently without moving PR #128.

## 8. Next dependency

NC.3A's schema/semantic contract gate is Windows-CI-qualified. The next implementation target is NC.3B, but it requires its own scope review and native Sharnou backend/import-table/ABI readiness audit before any CPUID instruction is emitted or run.
