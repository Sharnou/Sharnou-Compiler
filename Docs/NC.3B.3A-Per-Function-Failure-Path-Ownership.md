# NC.3B.3A — Per-Function Failure-Path Ownership and Unwind-Safe Code Ranges

**Status:** IMPLEMENTATION CONTRACT / NOT IMPLEMENTED / NOT QUALIFIED  
**Baseline:** NC.3B.2 exact code/test/workflow head `60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e`  
**Parent:** NC.3B.3 Win64 unwind design review  
**Purpose:** remove cross-function shared failure tails before static `.pdata`/`.xdata` emission.

## 1. Verified source findings

The following source was inspected from branch `nc3b/readiness-audit`:

- `Stage0/SharnouCompiler.ps1`, blob `9aa87eb6a547ed1d146eeb79b9ad1324c121c3e6`.
- `Tools/SharnouPEVerify.ps1`, blob `cc8164ccb128c893f5fae74a22d595b553b18aaa`.
- `Tests/Test-RbxAbiPreservation.ps1`, blob `6f0e9e8bae9d7f15f89244eb2be3602f986dba9e`.

The compiler emits arithmetic-overflow and runtime-failure branches to the literal shared label `__runtime_fail`. The references are present in integer unary/binary emission, file/console helpers, executable prologue checks, and the D3D11 helper's `$failLabel`. DynamicLibrary output emits one shared tail after all functions:

```text
__runtime_fail:
    xor eax,eax
    mov rsp,rbp
    pop rbp
    ret
```

The failure tail therefore consumes whichever function's RBP frame happens to be active. It is outside the caller function's own emitted range and is not independently describable by a conventional one-record-per-function `RUNTIME_FUNCTION` table when frames differ.

This is the concrete NC.3B.3A problem. Do not treat this document as a source repair.

## 2. Required code-generation model

Add explicit failure-path ownership to each emission context:

- `FunctionId`: stable compiler-assigned identity.
- `CodeStartOffset`: offset of the function's first prologue byte.
- `PrologueEndOffset`: offset immediately after its complete prologue.
- `NormalReturnStartOffset` and `NormalReturnEndOffset`.
- `RuntimeFailureLabel`: unique label owned by this context.
- `RuntimeFailureStartOffset` and `RuntimeFailureEndOffset`.
- `CodeEndOffset`: exclusive end of all bytes owned by this function.
- `FrameSize`, `SavedNonvolatileRegisters`, and prologue instruction-boundary records for NC.3B.3B/C.

Do not derive these boundaries by searching final machine-code byte sequences. Record them as the emitter appends bytes and marks labels.

All error-generating helpers must branch through the active emission context rather than hard-coding `__runtime_fail`. This includes arithmetic overflow/divide-by-zero, failed output calls, executable startup checks, and D3D11 failure branches.

## 3. Required emission layout

### 3.1 DynamicLibrary function

Emit each function as a self-contained range:

1. Unique function entry label.
2. Existing prologue and parameter stores.
3. Existing body and return-expression emission.
4. Normal epilogue ending in RET.
5. A unique, in-range runtime-failure label.
6. Failure return value (zero in the current ABI subset).
7. The same function's epilogue ending in RET.
8. Exclusive function end label.

The normal epilogue returns before the failure block. Every failure branch from that function targets only its own failure block. The failure block is inside that same non-overlapping code range and consumes that function's frame.

Functions must not fall through from one function range into another. Do not introduce a shared cleanup tail or a trampoline whose unwind semantics depend on an unknown caller frame.

The leaf `__dllmain` stub and `__sharnou_worker` callback may remain separate true-leaf ranges only after byte-level review confirms they do not allocate stack, call another function, or alter a nonvolatile register.

### 3.2 Executable entry context

The executable entry is a distinct frame owner. Give it an entry-specific failure label inside the entry code range. Preserve existing process-failure behavior: the entry failure path calls the current exit-process path with the existing nonzero failure code and must not return through a fabricated caller frame.

The entry function's normal termination and failure termination must both remain inside its own code range. Do not reuse a DynamicLibrary function-failure epilogue for the executable entry.

### 3.3 Helper emission

Replace direct literals such as `'__runtime_fail'` with a single checked helper that returns the active context's label. D3D11 helper code must consume that active label. Fail the compiler if an error-capable helper is emitted without an owning function/entry context.

The compiler must reject duplicate labels, missing labels, cross-context label references, and a failure label that is not contained within the owner's exclusive code range.

## 4. Label and range invariants

For every emitted non-leaf function:

- `Start < PrologueEnd <= NormalReturnStart < NormalReturnEnd <= FailureStart < FailureEnd <= End` for the canonical layout; if the implementation chooses another layout, prove the equivalent ordering with byte offsets.
- Both normal and failure epilogues restore exactly the frame state established by that function's prologue.
- All relative branches resolve to an instruction boundary inside the same function range, except documented calls to a separate function entry.
- Every function's code range is nonempty, non-overlapping, and contained within `.text`.
- No two functions share the same runtime-failure epilogue bytes.
- The failure-path result and status behavior are unchanged from the existing contract.
- The instruction-boundary map and prologue operation ledger are deterministic and serializable for the later unwind encoder.

The implementation must also enumerate all remaining `__runtime_fail` occurrences. The accepted result is zero unowned hard-coded references; the executable entry's unique failure label is permitted.

## 5. Required tests

### Positive code-layout matrix

At minimum, generate fixtures for:
1. One exported function with an arithmetic failure path.
2. Two exported functions with different local counts/frame sizes, each with its own failure path.
3. Nested Sharnou function calls where the callee fails and returns through its own frame.
4. Caller and callee each containing a failure path.
5. Executable entry with startup failure and arithmetic failure.
6. Print/output failure branch in executable mode.
7. D3D11 helper failure branches resolving to the active entry context.
8. Leaf DllMain and thread callback controls.

### Negative/adversarial matrix

Reject:
- shared failure label target used by two function contexts;
- a function branch into a different function's failure block;
- branch target outside the owning code range;
- duplicate or absent function-end labels;
- empty/overlapping/reversed function ranges;
- missing normal epilogue or missing failure epilogue;
- frame-size mismatch between owner context and either epilogue;
- unrecorded prologue instruction or contradictory instruction-boundary record.

Minimum acceptance: 16 uniquely named layout/negative assertions, 0 skips, independently reported.

### Regression requirements

On exact candidate head, preserve:
- NC.3A contract 62/62.
- R2.6 170/170.
- R2.7.1–R2.7.10 158/158.
- Frozen Stage 7A 23/23.
- NC.3B.1 stack probe 4/4.
- NC.3B.2 RBX preservation 12/12.
- DLL export profile 26/26, host invocation 33/33 and String ABI 11/11.

Do not edit frozen source files or rewrite historical evidence. Add a separate NC.3B.3A test harness and branch-specific Windows workflow. The evidence binder must bind source, tests, workflow, compiler output and reports to one exact head.

## 6. Handoff to NC.3B.3B–F

NC.3B.3A is a code-layout prerequisite only. After it passes:

- **3B.3B:** derive version-1 `UNWIND_INFO` from each function's recorded prologue operations.
- **3B.3C:** emit sorted `.pdata`, `.xdata`, and PE Exception Directory index 3.
- **3B.3D:** independently parse and mutation-test the structures.
- **3B.3E:** qualify `RtlLookupFunctionEntry` and `RtlVirtualUnwind` against actual Sharnou-generated non-leaf code.
- **3B.3F:** exact-head integration and evidence review.

A static range-map PASS does not qualify OS unwinding.

## 7. Hard boundaries

- No CPUID/XGETBV emitter or execution.
- No change to the existing import table.
- No Windows DLL binary copy, bundle, rename, replacement, or disguise.
- No C++, wrappers, CMake, external compiler, assembler, linker, or user-PC tool installation.
- Preserve no-import DynamicLibrary output unless a separate future milestone explicitly changes that profile.
- Keep all changes draft/unmerged until the exact-head Windows evidence and artifacts are independently inspected.

**Current disposition:** implementation contract generated; compiler source is unchanged; NC.3B.3A remains NOT IMPLEMENTED / NOT QUALIFIED.


## 8. Additional exact-head unwind blockers discovered during source inspection

The following two issues must be resolved in NC.3B.3A before NC.3B.3B can treat the emitted layout as unwindable.

### 8.1 Current epilogue is not in the documented Windows x64 epilogue grammar

The current emitter's `Emit-Epilogue` writes:

```asm
mov rsp, rbp
pop rbp
ret
```

The Windows x64 epilogue grammar does not permit an arbitrary `mov rsp,rbp` as the stack-trim instruction. For a frame-pointer function, the epilogue must use the permitted `lea rsp, displacement[FrameRegister]` form, then zero or more nonvolatile-register pops and a return or permitted tail jump.

For the former frame convention (`RBP = RSP` immediately after `push rbp`, before local allocation), the candidate LEA replacement would be:

```asm
lea rsp, [rbp+0]
pop rbp
ret
```

The emitted bytes, exact instruction boundaries, and OS epilogue recognition must be verified. All normal and per-function failure epilogues must use a documented legal form. Do not merely rename the old bytes in the metadata.

### 8.2 Body-time writes to nonvolatile RSI/RDI need unwind-state modeling

Source inspection found body-time nonvolatile-register saves/restores, including:
- `StringEqual`: saves RSI and RDI to frame slots, uses them for `repe cmpsb`, then reloads them.
- `MemoryFill`: saves RDI, uses `rep stosb`, then reloads RDI.

The current operations are not part of the function prologue. A function-level unwind record that describes only RBP and the fixed stack allocation would not by itself describe the changed RSI/RDI state if an exception/interrupt unwound from the interval after the body clobber and before restoration.

NC.3B.3A must inventory every write to a Windows x64 nonvolatile register over the entire function, not just prologue instructions. For the initial version-1 flags-zero profile, only two strategies are admitted:
1. Move the save into the function prologue and keep the register saved for the full function lifetime, with a matching POP in the legal epilogue.
2. Eliminate the nonvolatile clobber by using volatile registers or another proven equivalent sequence.

A split/chained unwind representation is explicitly out of scope for this initial chain because the NC.3B.3B encoder rejects CHAININFO. If neither admitted strategy can preserve behavior, stop and create a separately reviewed extension before continuing. A normal-return save/restore test is not sufficient to prove exception unwindability; the NC.3B.3E OS tests must construct a body context with deliberately clobbered nonvolatile registers and prove that RtlVirtualUnwind restores the prologue-saved sentinels.

### 8.3 Prologue operation offsets are instruction-end offsets

The unwind operation ledger must record the offset from function start to the byte immediately after the instruction that performs the corresponding operation. Unwind-code slots are ordered by descending offset. The prologue must fit the version-1 one-byte `SizeOfProlog` / code-offset limits; fail closed if any supported prologue exceeds 255 bytes.

### References for these corrections

- Microsoft x64 prolog/epilog grammar: https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog
- Microsoft x64 unwind-code operation ordering and offsets: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64

**Consequence:** NC.3B.3A acceptance now requires both OS-recognizable epilogues and a complete nonvolatile-register state-transition inventory. The previously listed 16 layout assertions remain a minimum; add dedicated positive/negative assertions for these newly found cases.


### 8.4 Executable-entry API setup must not remain inside the unwind prologue

A further source inspection of Emit-Prologue found that the Executable path emits GetStdHandle, a Win64 call home area, a call through the IAT, status checks, and branches to the runtime-failure path before function-body emission begins.

A Windows x64 prologue is a restricted instruction region. Arbitrary runtime API calls and general failure branches must not be hidden inside the prologue merely because they are emitted by a function named Emit-Prologue.

NC.3B.3A must:
- end the formal prologue immediately after all supported frame setup and parameter-home stores;
- record PrologueEndOffset at that exact byte boundary;
- move executable-entry GetStdHandle/runtime initialization into the entry function body, after the formal prologue boundary;
- route initialization failures to the entry-owned failure/termination path;
- test a ControlPc immediately before and after the prologue boundary;
- reject any call instruction or unclassified control-flow operation inside the formal prologue unless it is an explicitly admitted and separately tested stack-probe sequence.

The entry's unwind record must describe only genuine prologue operations. The main entry body may then call the existing Windows API under the normal Win64 call-alignment/home-space contract.


### 8.5 Initial version-1 profile forbids body-only nonvolatile save phases

The NC.3B.3B initial encoder profile deliberately supports Flags=0 and does not implement UNW_FLAG_CHAININFO. Therefore, the initial NC.3B.3A implementation must not leave a nonvolatile register saved only during a body interval.

Required policy:
- Determine each function's nonvolatile register clobber set before code emission.
- Add the required nonvolatile registers to that function's prologue save list.
- Push them after establishing RBP and before allocating the local frame; record one UWOP_PUSH_NONVOL per saved register.
- Include the pushed-register bytes in the total RBP-relative frame extent; compute the SUB RSP amount separately so the final body RSP remains 16-byte aligned.
- Restore registers in reverse push order using POP instructions in the epilogue. The legal epilogue begins with LEA RSP, negative-push-byte-count[RBP], followed by those POPs, POP RBP, RET.
- Remove the redundant body-only save/restore sequences in StringEqual and MemoryFill once their function-wide prologues own RSI/RDI.
- Make the opt-in NC.3B.2 RBX test intrinsic declare RBX as a function-wide nonvolatile clobber, so the compiler saves it in the prologue and restores it in the common epilogue; the intrinsic only performs the deliberate body clobber.
- If a body operation cannot be converted to this full-function-save model or rewritten with volatile registers, stop NC.3B.3A and design a separately authorized chained/split-unwind extension before proceeding.

For version 1, every nonvolatile register modified by a function is saved for the entire function lifetime in the admitted prologue. No body-phase split or chained RUNTIME_FUNCTION records are accepted.

Update frame arithmetic explicitly:
- FramePointerOffsetBytes = 0xF0; FrameRegister=RBP; FrameOffset=15.
- Let n be the number of additional saved nonvolatile registers, excluding mandatory RBP. PushedNonvolatileBytes = 8 * (1+n), including saved RBP.
- The function-entry RSP is 8 mod 16. After PUSH RBP and n additional pushes, the current RSP is (-8n) mod 16. Choose SubAllocationBytes = AlignUp(RequiredLocalBytes + 8*n, 16) - 8*n. This guarantees RequiredLocalBytes fit and body RSP is 16-byte aligned. Thus SubAllocationBytes is 0 mod 16 when n is even and 8 mod 16 when n is odd.
- TotalStackDeltaBytes = PushedNonvolatileBytes + SubAllocationBytes; this is 8 mod 16 relative to function-entry RSP, as required to turn entry RSP (8 mod 16) into an aligned body RSP. Do not require the total delta itself to be 16-byte aligned.
- The .xdata allocation unwind op describes SubAllocationBytes; each pushed register has its own UWOP_PUSH_NONVOL; UWOP_SET_FPREG describes the LEA RBP after allocation.
- Local-slot displacement is SlotPosition-FramePointerOffsetBytes, not SlotPosition-FrameSize.


### 8.6 NC.3B.2 RBX regression must keep its 12-case contract while changing its byte oracle

The existing NC.3B.2 test harness searches for a body sequence that stores RBX to an RBP-relative slot, clobbers RBX, and reloads it. That exact byte pattern is incompatible with the v1 whole-function-prologue save policy.

NC.3B.3A implementation must update the NC.3B.2 byte-level assertion to verify:
- the generated function prologue pushes RBX before the body;
- the body performs the deliberate test clobber;
- the legal common epilogue restores RBX by POP in reverse prologue push order;
- the caller-sentinel thunk still observes the exact incoming RBX value after return;
- the test-only intrinsic remains unavailable unless the explicit internal ABI test switch is supplied.

Keep the frozen NC.3B.2 case count at 12/12. Rename/rewrite the relevant assertion in place only if the evidence policy permits the NC.3B-specific suite's source identity update; otherwise add a separate NC.3B.3A-qualified test harness and preserve the original 12/12 historical artifact as historical evidence. Do not claim the old body-store pattern remains the accepted encoding.


### 8.7 Freeze the standard prologue ordering and frame-pointer anchor

The initial v1 prologue ordering is deliberately aligned with the documented Windows x64 sequence of nonvolatile pushes, fixed allocation, then frame-pointer establishment:

1. PUSH RBP.
2. PUSH each additional saved nonvolatile GPR required by the function.
3. Perform the Sharnou volatile page-probe loop from the current RSP.
4. SUB RSP, SubAllocationBytes.
5. LEA RBP, [RSP+0xF0].
6. Home parameters and finish any explicitly admitted prologue-only stores.
7. Mark PrologueEndOffset before executable-entry initialization or function body code.

The version-1 UNWIND_INFO frame fields are RBP register code 5 and FrameOffset nibble 15 (0xF0 bytes). SubAllocationBytes must exceed 0xF0. The frame-slot address formula is RBP + SlotPosition - 0xF0. The epilogue begins LEA RSP, [RBP + SubAllocationBytes - 0xF0], then POPs the additional saved nonvolatile registers in reverse order, POP RBP, RET.

Do not keep the former MOV RBP,RSP frame-establishment instruction in this v1 prologue. The OS qualification must verify the new prologue and epilogue sequence at each legal instruction boundary.

### 8.8 Exact frame allocation formula

Let:
- n = count of additional nonvolatile GPRs pushed after mandatory RBP.
- P = 8 * (1+n) = total bytes pushed (RBP plus additional registers).
- R = RequiredLocalBytes from the finalized slot/scratch layout.
- S = SubAllocationBytes, the exact SUB RSP immediate.

Set:
`S = AlignUp(R + 8*n, 16) - 8*n`.

This guarantees S >= R, S is a multiple of 8, and S mod 16 is 0 for even n / 8 for odd n. Starting from Windows x64 function-entry RSP mod16=8, PUSH RBP plus n extra pushes and SUB S yields body RSP mod16=0. P+S is therefore 8 mod16 relative to entry, not 0 mod16.

Use checked integer arithmetic. Reject any underflow/overflow, S smaller than the highest frame slot extent, or S greater than the current Stage0 frame cap. The page-probe loop touches the exact S-byte target after the pushes; the 0xF0 frame-pointer anchor must lie inside the allocated region.