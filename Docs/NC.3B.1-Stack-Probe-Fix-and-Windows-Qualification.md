# NC.3B.1 — Sharnou-Owned Win64 Stack Probe Fix

**Status:** WINDOWS_CI_PASS_PAGE_PROBE_AND_LARGE_FRAME
**Branch:** nc3b/readiness-audit
**Final combined code/test/workflow head:** 1d18c5110fa23061510c86f928b3da0a9d985256
**Tracking issue:** [#151 — NC.3B readiness blockers](https://github.com/Sharnou/Sharnou-Compiler/issues/151)

## 1. Defect and root cause

The Stage 0 compiler's frame-size formula reserves at least 0x1110 bytes (4,368 bytes), while its old prologue performed a single SUB RSP, frameSize. This crossed the 4 KiB Windows stack-page threshold without probing each page first. Microsoft documents that fixed stack allocations of one page or more must probe the stack before RSP is changed. The original direct subtraction therefore was not a production-safe large-frame prologue.

## 2. Sharnou-native repair

Added Emit-StackProbe to Stage0/SharnouCompiler.ps1:

- Validate that the requested frame size is positive and 16-byte aligned.
- For a frame smaller than 0x1000, emit the existing direct stack subtraction.
- For a frame of 0x1000 bytes or more, calculate the exact target stack address in volatile R10 while RSP is unchanged.
- Initialize volatile RAX to the original RSP and step downward by exactly 0x1000 bytes.
- Compare each candidate address with the target; touch each intermediate page with a memory-read instruction.
- Touch the exact final target address, then and only then subtract the full frame size from RSP.
- Use only volatile RAX and R10 for the probing sequence; argument registers are not repurposed.
- Do not call __chkstk, CRT functions or any external helper. No import-table changes are made.

The implementation is Sharnou-owned machine-code emission. It does not add C++, C++ wrappers, CMake, external toolchain dependencies or any user-PC software installation.

## 3. Regression preservation and fixture

Added Examples/ControlFlow/LargeStackFrame.sharnou with 300 locals and expected output 300. Build.ps1 and Run.ps1 include the fixture.

Added Tests/Test-StackProbe.ps1 as a separate test harness. It compiles the fixture using the Sharnou Stage 0 compiler, verifies the generated PE, executes it, checks output 300, parses the .text prologue, validates the page-step/touch sequence, checks the frame immediate is greater than one page and 16-byte aligned, and confirms the final SUB RSP uses exactly the probed frame size.

The existing frozen Tests/Test-Stage7A.ps1 was restored to its original blob 80d8df1c9a6da7c8fb6f2b414c2929f07ba44804. The frozen Stage 7A suite remains exactly 23 tests. An earlier experiment temporarily increased it to 25, which correctly failed the R2.7.10 evidence binder's exact 23-case expectation; that change was reverted and the additional stack-probe tests were isolated in their own harness and workflow step.

## 4. Exact Windows evidence

### Combined compiler and stack-probe gate

[Run 47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507), job 145107728603, exact head 1d18c5110fa23061510c86f928b3da0a9d985256 — SUCCESS.

- R2.6: 170/170.
- R2.7.1–R2.7.10: 158/158.
- Frozen Stage 7A: 23/23.
- NC.3B.1 separate stack-probe step: SUCCESS.
- R2.7.10 exact-head evidence binding: PASS for 124 tracked inputs.
- Evidence artifact 15848224686, 12,213 bytes; ZIP SHA-256 7457e700103be927e3d7acf3bcddbbf8078290ae77a52ede318849665cfaebbe.

### DLL, host ABI and stack-probe regression

[Run 47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682), job 145107729030, same exact head — SUCCESS.

- PE32+ DLL export profile: 26/26.
- Native DLL host invocation: 33/33.
- Internal Win64 String pointer/length ABI: 11/11.
- Frozen Stage 7A: 23/23.
- NC.3B.1 stack-probe step: 4/4.
- Actual Sharnou-generated DLL SHA-256: 59a7ae4630a39a0ac65cd884426f7c457f56abcf933ca2fb1ea23b67a7aaf0a2.
- Evidence artifact 15850512264, 4,459 bytes; ZIP SHA-256 b8c4a251612f0017ff4b816551cd51e9391833d9709d6876e2c9784111bcec33.

### Isolated stack-probe run

[Run 47352234261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352234261), job 145107387280 — SUCCESS, 4/4. The frame size was 0x36A0. The PE passed SharnouPEVerify, executed natively and printed 300. Executable SHA-256: 903C45CDF3A0BFE11F09B9D9EB0C34684F01610CAB00FF293C1CA571211D743F.

## 5. Qualification boundary

This is Windows CI evidence on the hosted Windows runner, not a claim of user-PC testing. It proves the emitted page-stepped sequence executes for the tested 0x36A0-byte frame and that the test verified the exact frame immediate and sequence. The test suite does not yet separately instantiate exact 0x1000 or 0x1010 frame sizes, alternate Windows page sizes, or every possible large-frame value. The current compiler's minimum calculated frame is 0x1110, so its generated functions exercise the page-probe path.

This work does not add .pdata/.xdata unwind metadata and does not close the separate Windows x64 exception/unwind policy. It does not prove RBX preservation around CPUID because no CPUID path exists yet.

## 6. User-PC and source policy

Sharnou Engine.exe remains the only program permitted to be downloaded and installed on the user's PC. GitHub Actions used only its pre-provisioned runner environment. No external compiler, assembler, linker, package, driver, utility, C++ wrapper or CMake project was installed or added. No AOCL source or SimNow data was copied. REA remains mandatory for any future external code/data/documentation item; no Intel/AMD vendor contact occurred.

## 7. Result and next dependency

NC.3B.1 is complete to the tested multi-page frame boundary. Stack probing is removed from the active blocker list. CPUID execution remains unauthorized because RBX nonvolatile preservation, Windows x64 unwind policy, and the four-register request/result buffer ABI have not been implemented and qualified. The next target is NC.3B.2 — RBX preservation and call-boundary ABI qualification.

## 8. Requalification on the final NC.3B candidate head

The candidate branch reran the full NC.3A contract suite on the exact current NC.3B source/test/workflow head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1:

- [Windows run 47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013), job 145115539780 — SUCCESS.
- NC.3A contract suite: 62/62, 0 failures, 0 errors, 0 skipped.
- R2.6: 170/170; R2.7.1–R2.7.10: 158/158; frozen Stage 7A: 23/23; NC.3B.1 stack-probe test: 4/4.
- R2.7.10 exact-head evidence binding: PASS for 124 tracked source/evidence inputs.
- Metadata artifact 15851541082, 12,205 bytes; ZIP SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1.

This run closes the NC.3A-on-NC.3B exact-candidate regression gate. It remains static contract validation for NC.3A; no CPUID or XGETBV instruction ran and no processor affinity was changed.