# E.3.6.4-NP — String Pointer-Null Observation Builtin

**Disposition:** IMPLEMENTATION CANDIDATE COMMITTED; WINDOWS QUALIFICATION PENDING; NOT ACCEPTED.  
**Tracking issue:** [#221](https://github.com/Sharnou/Sharnou-Compiler/issues/221).  
**Isolated branch:** `feature/string-null-observability-e35a-20261208`.  
**Starting accepted Compiler commit:** `2ab1ff8b90d4329e3b784ea023d3b3f8179e4794`.  
**Accepted ABI reference:** `Docs/H4.0-E.3.6.4-ABI-String-Pointer-Length-Calling-Convention.md`.

## 1. Problem and intended contract

The accepted Sharnou String ABI transports each typed String as a 64-bit pointer and a 32-bit byte length in two consecutive Windows x64 GP argument slots. The source-level builtin registry previously had no way to inspect the pointer slot independently of the byte length.

The E1 SHL1 contract requires a native API to distinguish:

- valid empty counted String: pointer is non-null, byte length is zero;
- null String: pointer is zero, regardless of byte length.

A bounded byte-read or byte-write intrinsic cannot provide this distinction because it must report the same invalid operation when the pointer is null or when the index/capacity is invalid. Inferring nullness from a zero length is incorrect.

## 2. Minimal additive builtin

One additive builtin is introduced:

`int sh_string_is_null(string value)`

Normative behavior:

| Pointer slot | Byte length | Return |
|---|---:|---:|
| zero | 0 | 1 |
| zero | nonzero | 1 |
| nonzero | 0 | 0 |
| nonzero | nonzero | 0 |

The intrinsic **must inspect only the 64-bit pointer value**. It must not dereference the pointer, inspect its target bytes, infer nullness from length, mutate the pointer/length pair, or call an operating-system API. The return is exactly integer 0 or 1.

Type and arity are fixed: exactly one typed String argument; Integer return. Integer or untyped arguments are rejected. Missing and additional arguments are rejected at compile time with located diagnostics.

## 3. Code-generation implementation

The exact accepted String expression lowering leaves the pointer in RAX and its byte length in EDX. The new builtin uses only:

- `TEST RAX,RAX` — tests the pointer slot;
- `SETZ AL` — yields 1 when the pointer is zero, otherwise 0;
- `MOVZX EAX,AL` — returns the canonical 32-bit integer result.

The emitted instruction bytes are `48 85 C0 0F 94 C0 0F B6 C0`.

This path is inline compiler code generation. It introduces no function call, helper, allocation, stack argument, import, third-party runtime or OS dependency. It does not alter String expression marshalling, the four GP-slot limit, register placement, shadow-space rules, exported entrypoint convention or the existing StringLength/StringEqual operations.

## 4. Frozen source and test identities

| Component | Path | Expected identity |
|---|---|---|
| Starting Compiler source | `Stage0/SharnouCompiler.ps1` | accepted base `2ab1ff8b90d4329e3b784ea023d3b3f8179e4794`; implementation blob recorded in issue/workflow report |
| Existing String ABI regression | `Tests/Test-StringPointerLengthAbi.ps1` | blob `2493ace307478e5bdbef105caf002d1b021253ae` (must remain byte-identical) |
| New primary qualification | `Tests/Test-StringNullObservation.ps1` | exact workflow-head blob |
| Independent package reviewer | `Tests/Inspect-StringNullObservationCandidate.ps1` | exact workflow-head blob |
| Qualification workflow | `.github/workflows/string-null-observation.yml` | exact workflow-head blob |
| Machine-readable matrix | `Tests/E.3.6.4-String-Null-Observation-Matrix.json` | pinned by exact workflow head |

The qualification head must descend from the accepted base commit. The existing String ABI test file and accepted ABI reference document are not modified.

## 5. Exact native qualification fixture

The fixture compiles as a real Sharnou DynamicLibrary and exports exactly one function with two String arguments:

`int SharnouStringNullObservationProbe(String first_text, String second_text)`

The function computes:

`first_is_null + (second_is_null * 2)`

Therefore bit 0 reports the first pointer slot (RCX) and bit 1 reports the second pointer slot (R8); their length slots remain in RDX and R9, respectively. This tests pointer observation at both String argument positions using the established four-slot ABI.

The 11 native vectors include:
1. both pointers non-null with both lengths zero;
2. first pointer null, zero length;
3. second pointer null, zero length;
4. both pointers null, zero lengths;
5. first pointer null with positive length;
6. second pointer null with positive length;
7. both pointers null with positive lengths;
8. both pointers non-null with positive lengths;
9. first non-null empty and second non-empty;
10. first non-empty and second non-null empty;
11. first pointer null with maximum u32 length and second pointer non-null empty.

Every non-null pointer must be a fresh, valid allocation above 4 GiB. Each call gets separate fresh spans. The test confirms no input guard bytes change. Null pointer/positive length cases must not dereference null; the intrinsic is only a pointer comparison.

Three negative compile fixtures verify rejection of an Integer argument, a missing argument and an additional argument.

## 6. Runtime, PE and regression qualification

Primary qualification runs on Windows Server 2022 AMD64, build 20348, in a 64-bit process. It verifies:
- exact workflow-head Compiler checkout and accepted-base ancestry;
- exact implementation source blob and unchanged prior ABI-test blob;
- four inherited Compiler regression suites: 26 + 33 + 11 + 23 = 93/93;
- unchanged existing String pointer/length ABI suite: 11/11;
- successful compilation by the Sharnou Compiler as a DynamicLibrary;
- SharnouPEVerify success;
- actual PE bytes: AMD64, PE32+, DLL, exactly one executable-backed non-forwarded export;
- normal import, delay-import and CLR directories absent;
- all emitted AMD64 .pdata/.xdata unwind records encountered in the actual PE are structurally decoded;
- 11/11 exact native pointer-null results, including zero and nonzero lengths for null and non-null pointers;
- complete source/compiler/DLL identities, test rows and closed SHA-256/byte-size manifest.

The second Windows job must download the exact primary artifact from the same workflow run. It independently checks the ZIP entry set, manifest, every file size/hash, the actual downloaded DLL SHA and the PE export/import/unwind structure. It then loads the downloaded DLL itself and independently replays all 11 pointer/length cases using the direct Win64 four-slot entrypoint. It must not rebuild a replacement DLL.

Both jobs must use the same exact workflow head. The downloaded reviewer output is a separate artifact and report.

## 7. ACCEPT criteria

The capability may be marked ACCEPT only after:
1. the exact-head primary Windows job succeeds;
2. Compiler regressions pass exactly 93/93;
3. the unchanged String ABI suite passes 11/11;
4. new builtin positive compilation and all three negative type/arity diagnostics pass;
5. all 11 native calls return the exact expected bitfield;
6. nullness follows the pointer only, not the byte length;
7. all non-null pointers are above 4 GiB and fresh per invocation;
8. PE/export/import and unwind checks pass on the actual emitted DLL;
9. the primary candidate ZIP is a closed, CRC-readable, hash/size-verified package;
10. the separate downloaded-artifact reviewer independently verifies all payloads and replays all 11 calls against the exact same DLL bytes;
11. primary and reviewer DLL hashes and sizes agree;
12. no E1 contract change, String ABI change, OS import or external runtime dependency was introduced.

Missing, stale, conflicting or owner-report-only evidence means DEFER/REVISE. A green workflow alone is not acceptance.

## 8. E3.5 integration boundary

This capability does not itself accept E3.5-A. After this Compiler qualification is independently ACCEPTED, E3.5 must update its pinned Compiler commit and source/compiler blob references under a controlled revision. The E3.5 production source can then apply pointer-null checks to the input and output String arguments before checking output capacity, preserving E1's required `-1` before `-2` precedence.

No E1 response-header field, status, transport return, token record, pointer/length ABI slot, accepted String ABI baseline or prior E3.1–E3.4 evidence is changed. The E3.5 Engine branch must not use this implementation candidate before its Compiler gate passes and the new Compiler pin is formally synchronized.

No PR, merge, release, default-branch promotion or Compiler baseline promotion is part of this work.
