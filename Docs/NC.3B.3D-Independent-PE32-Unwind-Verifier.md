# NC.3B.3D — Independent PE32+ Unwind Metadata Verifier

**Status:** VERIFIER IMPLEMENTATION CONTRACT / NOT IMPLEMENTED / NOT QUALIFIED  
**Parent:** NC.3B.3C PE section and Exception Directory integration  
**Baseline:** NC.3B.3C current candidate head 19d404fd9f084493b5e4bdc7df469c967848ad11  
**Scope:** Independent parser and adversarial verifier tests. Windows OS execution is NC.3B.3E.

## 1. Objective and independence

Implement an independent reader for the serialized PE32+ image. The verifier must not consume compiler emitter objects, in-memory function structures, already-decoded linker records, or the encoder's own parse results as its source of truth. It starts from file bytes and validates the PE headers, section map, Exception Directory, RUNTIME_FUNCTION array, and each UNWIND_INFO record.

The verifier may compare its independent byte parse to a separately hashed emission/link map after the parse is complete. The link map is a cross-check, not the input to the parser.

The verifier supports only the admitted AMD64 PE32+ version-1, flags-zero subset. Unsupported metadata fails closed.

## 2. PE header and section validation

- Require MZ, PE signature, AMD64 COFF Machine 0x8664, PE32+ Optional Header 0x20B.
- Check e_lfanew, optional-header bounds, section-table bounds, NumberOfRvaAndSizes, SectionAlignment, FileAlignment, SizeOfHeaders and SizeOfImage.
- Require unique section names and non-overlapping raw and virtual section ranges.
- Require .text executable and read-only or read/execute according to the existing profile; require .pdata and .xdata read-only, non-executable, initialized-data sections.
- Check all raw pointer/size arithmetic using checked unsigned ranges; reject wraparound, truncation, overlapping raw data and data beyond EOF.
- Check section raw size alignment and virtual placement alignment independently.
- Resolve each RVA through a section mapping that distinguishes virtual extent from raw-backed extent. Metadata bytes must be backed by raw data; a zero-filled virtual tail is not a valid place for unwind records.
- Verify .pdata/.xdata are present exactly once for an image with nonleaf function entries. An all-leaf image must have no Exception Directory and no fabricated record array.

## 3. Exception Directory and RUNTIME_FUNCTION

Read DataDirectory index 3 from OptionalHeader + 136.

- RVA=0 and Size=0 is the only accepted absent-directory representation.
- A present directory must be fully backed by .pdata and its byte size must be nonzero and divisible by 12.
- Directory RVA must equal the .pdata section RVA for this Sharnou profile; directory size must not exceed the section's logical virtual/raw content.
- Parse exactly Size/12 records; do not scan padding as extra entries.
- Each BeginAddress, EndAddress and UnwindData is a 32-bit image-relative RVA.
- Require BeginAddress < EndAddress.
- Require BeginAddress strictly ascending. Reject duplicate begins.
- Require every range to be non-overlapping and wholly inside raw-backed executable .text bytes.
- Require UnwindData to be DWORD aligned and resolve to a complete UNWIND_INFO header and variable-length record inside .xdata.
- Reject a function table entry that points into headers, .rdata, .idata, .reloc, .edata, .pdata, .xdata or unmapped virtual space.
- For this initial flags-zero v1 profile, require exactly one nonleaf function range per source function and no split/chained RUNTIME_FUNCTION fragments. Reject CHAININFO flags and any extra fragment until a separately designed extension is admitted.

## 4. Independent UNWIND_INFO parser

Read the four-byte header, then exactly CountOfCodes 16-bit slots.

- Version must equal 1.
- Flags must equal zero in this milestone.
- SizeOfProlog must be <=255 and <= the function range length.
- CountOfCodes is a slot count, not an opcode count.
- FrameRegister is zero or a supported nonvolatile register; the initial RBP frame uses code 5.
- FrameOffset is a 4-bit value scaled by 16.
- The unwind-code array must fit completely within .xdata.
- If CountOfCodes is odd, the alignment slot must be present and equal zero for this deterministic Sharnou profile.
- Since Flags=0, no handler RVA, language-specific handler data, or chained RUNTIME_FUNCTION payload may follow the padded code slots.
- The record's complete length must fit inside .xdata; the next record must begin at a DWORD-aligned RVA.
- Record starts, lengths, and alignments must be checked without overflow.

### 4.1 Operation decoding and policy

Decode the low nibble as UnwindOp and the high nibble as OpInfo from the second slot byte.

Admitted operations and validation:
- UWOP_PUSH_NONVOL (0): OpInfo must name RBX, RBP, RSI, RDI, R12–R15; one slot.
- UWOP_ALLOC_LARGE (1): OpInfo 0 consumes one additional slot whose unsigned value is scaled by 8; OpInfo 1 consumes two further slots as an unscaled little-endian uint32; all other OpInfo values reject.
- UWOP_ALLOC_SMALL (2): OpInfo 0–15 represents 8–128 bytes in multiples of 8.
- UWOP_SET_FPREG (3): OpInfo must be zero; FrameRegister must be nonzero.
- UWOP_SAVE_NONVOL (4): OpInfo must name a nonvolatile GPR; next slot contains a scaled-by-8 stack offset.
- UWOP_SAVE_NONVOL_FAR (5): OpInfo must name a nonvolatile GPR; next two slots contain an unscaled uint32 stack offset.

Reject unsupported opcodes including XMM saves and PUSH_MACHFRAME until separately implemented. Reject volatile GPRs, RSP as a saved register, reserved OpInfo values, truncated operands, impossible stack offsets, and invalid allocation sizes.

### 4.2 Ordering and prologue-byte consistency

- Primary operation slots must appear in descending CodeOffset order.
- Operand slots are consumed as part of their primary operation and must not be misread as independent codes.
- CodeOffset must be nonzero where required, never exceed SizeOfProlog, and match an instruction-end boundary in the independently checked prologue subset.
- The verifier must independently recognize the admitted prologue instructions (PUSH RBP, MOV RBP,RSP, the PUSH RBP / additional nonvolatile PUSH sequence, specific volatile page-probe loop, SUB RSP immediate, LEA RBP,[RSP+0xF0], and admitted parameter-home stores) and compare their offsets/immediates to the decoded unwind operations.
- This is a bounded instruction recognizer for the exact Sharnou prologue subset, not a claim to be a general x86-64 disassembler.
- The stack allocation operation must match the actual SUB RSP immediate and NC.3B.1 page-probe frame-size check.
- Frame-register declaration and SET_FPREG code must agree. For the v1 frame convention, register code 5 and FrameOffset nibble 15 (0xF0 bytes) are expected.
- All nonvolatile writes and saved-register phases from the NC.3B.3A accepted design must be represented by valid ranges/unwind states. A normal-return test alone is not evidence.

## 5. Link-map cross-check

After independent parsing, compare:
- source commit and PE SHA-256;
- section RVAs, virtual sizes, raw pointers and raw sizes;
- Exception Directory RVA/size/record count;
- each record's Begin/End/Unwind RVAs;
- decoded operation list and record digest;
- leaf/nonleaf classification;
- old import/export/relocation RVA inventory.

If the link map disagrees with the bytes, reject and retain both reports for diagnosis. Never rewrite the PE to make the report pass.

## 6. Minimum adversarial mutation matrix

At least 28 separately named mutations, each changing one targeted field or boundary:

1. Invalid MZ.
2. Invalid PE signature.
3. Non-AMD64 machine.
4. Non-PE32+ optional header.
5. Truncated section table.
6. Duplicate .pdata section.
7. Missing .xdata section.
8. Writable or executable .xdata flags.
9. Exception Directory RVA outside any section.
10. Exception Directory size not divisible by 12.
11. Directory points to wrong section.
12. Directory range beyond .pdata raw bytes.
13. BeginAddress equals EndAddress.
14. BeginAddress greater than EndAddress.
15. Unsorted records.
16. Duplicate BeginAddress.
17. Overlapping function ranges.
18. Function range outside executable .text.
19. UnwindData not DWORD aligned.
20. UnwindData outside .xdata.
21. Truncated UNWIND_INFO header.
22. Unsupported version.
23. Unsupported flags.
24. Truncated unwind-code array.
25. Missing or nonzero alignment slot.
26. Unknown opcode or invalid OpInfo.
27. Truncated ALLOC_LARGE/SAVE_NONVOL operand.
28. Descending-order violation or CodeOffset past SizeOfProlog.
29. CodeOffset not an admitted instruction boundary.
30. Allocation size disagrees with SUB RSP immediate.
31. Nonvolatile save offset outside frame.
32. Unwind range omits a required body-state phase.

Every mutated PE is a verifier input only. It must never be loaded or executed. Preserve mutation file, target offset, before/after bytes, classification, verifier diagnostic, and SHA-256.

## 7. Positive fixtures

At least six independently generated Sharnou PE fixtures:
- executable entry with nonleaf unwind record;
- single-function DLL with leaf DllMain and nonleaf export;
- multiple exports with distinct frame sizes;
- stack-probed multi-page frame;
- per-function failure epilogue range;
- function with full-function prologue-saved nonvolatile registers (RBX/RSI/RDI) and matching epilogue POPs.

Also include a true-leaf control with no Exception Directory.

## 8. Evidence and acceptance

Minimum acceptance:
- 6 positive PE controls.
- 28 negative mutations.
- 16 section/directory/link-map invariants.
- 12 unwind-opcode/slot/order invariants.
- 0 skipped required cases.
- exact source/test/workflow head binding.
- all generated valid PE fixtures retained with SHA-256.
- no mutated fixture executed.
- frozen NC.3A/R2.6/R2.7/Stage7A/NC.3B.1/NC.3B.2 regressions pass unchanged.

The Windows OS APIs are not called by this offline PE parser milestone. A verifier PASS must not be described as a Windows OS unwind PASS.

## 9. Hard boundaries and reference material

- No CPUID/XGETBV emission or execution.
- No compiler promotion, merge, release, or default-branch change.
- No new imports or DLL payload.
- No external compiler/assembler/linker or user-PC installation.
- REA applies before copying/adapting/redistributing any external implementation source or data.

Normative references:
- https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog

**Disposition:** verifier contract only. No independent parser, mutation suite, or qualification results are claimed.
