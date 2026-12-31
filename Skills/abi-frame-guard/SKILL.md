# abi-frame-guard

Purpose: block Win64 ABI, frame-layout, and unwind regressions before native code generation.

Required inputs: generated PE32+ images; Test-Win64AbiPlanner.ps1; Test-RbxAbiPreservation.ps1; Test-StackProbe.ps1; SharnouWin64Abi.psm1; PE stack reserve/commit fields.

Audit:
1. Enumerate touched nonvolatile GPRs (RBX, RBP, RSI, RDI, R12–R15); prove save/restore or preservation.
2. Verify push order, frame establishment, 32-byte shadow space, 16-byte call-site alignment, stack-argument offsets, and epilogue symmetry.
3. Validate sorted, bounded, non-overlapping RUNTIME_FUNCTION ranges and supported Version-1 UNWIND_INFO references.
4. Reconcile TotalStackDeltaBytes with SizeOfStackReserve and SizeOfStackCommit; verify page-by-page probing, including the partial final page.
5. Execute all three ABI suites and retain PE hashes and raw logs.

Fail closed on missing register coverage, unwind asymmetry, misalignment, unprobed large frames, budget mismatch, absent logs, or verifier errors. Source comments and build success alone are not evidence.

Output: the compiler-skills evidence manifest contains subtest exits, timings, Stage3 PE SHA-256 and stack reserve/commit.
