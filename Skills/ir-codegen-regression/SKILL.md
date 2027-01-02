# ir-codegen-regression

Purpose: ensure every IR/backend defect becomes a permanent, reproducible test.

Required workflow:
1. Preserve raw failure logs and reduce the failure to a deterministic minimal reproducer.
2. Classify the failure as frontend, semantic/ownership, typed-IR construction/verification, x64 codegen/ABI, PE linker/import/relocation/unwind, or runtime.
3. Record the invariant and responsible bounded structure; distinguish root cause from downstream symptom.
4. Keep the patch scoped to the owning module and directly dependent contracts. Never weaken verifier assertions.
5. Lock a positive/negative fixture with explicit output/exit expectations and invoke it from the owning suite.
6. Execute the fixture on relevant compiler stages and preserve exact stdout/exit behavior.

Current locked case REG-20261231-FUNCTION-OFFSET-257: 257 declared functions cross the previous 512-Int64 / 256-function boundary. The fixed 640-entry offset region covers the 320-function backend bound (two offsets per function). Tests/Test-Stage8C2.ps1 compiles and runs the fixture and also executes the full 11-module bootstrap.

Tests/Regression/index.json is the registry. Missing reproduction, fault classification, scoped patch, fixture lock, or runtime execution means REVISE/DEFER.
