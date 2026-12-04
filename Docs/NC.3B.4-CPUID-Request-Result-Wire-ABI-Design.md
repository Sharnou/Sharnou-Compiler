# NC.3B.4 — CPUID Request/Result Wire ABI Design (Draft)

**Date:** 2026-12-04  
**Status:** PROPOSED / STATIC DESIGN ONLY / NOT IMPLEMENTED / NOT FROZEN  
**Predecessors:** NC.3A 62/62; NC.3B.1 stack probe pass; NC.3B.2 RBX preservation fixture pass; NC.3B.3 unwind design complete but implementation blocked.  
**Decision:** no CPUID or XGETBV instruction is authorized by this document.

## 1. Objective

Define a bounded binary interface for one CPUID leaf/subleaf request and its four-register result, without adding unsigned or tuple types to the current Sharnou source language and without changing the existing PE import table.

The current exported native ABI accepts exactly two String arguments. Each String consumes two Windows x64 general-purpose argument slots (pointer and byte length), so the arguments occupy RCX/RDX and R8/R9. This provides a direct request/output-buffer boundary without converting register bit patterns through the signed 32-bit Integer type.

## 2. Proposed export signature

Proposed native surface:

`export fn Sharnou_RE_CPUIDQuery(string request, string response) { ... }`

The function's EAX return value is a signed 32-bit status. The two String parameters are borrowed pointer/length spans; they are not retained after return.

This signature uses the existing four-register-slot string ABI:
- RCX = request pointer
- RDX = request byte length
- R8 = response pointer
- R9 = response byte length

No additional imports, C++ wrappers, C ABI compiler, CMake, or dynamic allocation are needed for the interface itself.

## 3. Request buffer: exactly 8 bytes

| Offset | Size | Field | Encoding |
|---:|---:|---|---|
| 0 | 4 | CPUID leaf input | unsigned 32-bit little-endian |
| 4 | 4 | CPUID subleaf input (ECX input) | unsigned 32-bit little-endian |

Input mapping is exact:
- EAX input = request[0..3].
- ECX input = request[4..7].
- No signed conversion or arithmetic normalization is permitted.
- Every 32-bit input bit pattern is preserved as supplied by the caller.
- A nonzero subleaf is a normal valid request value and must be preserved exactly.

The query layer must not silently substitute a default subleaf or collapse distinct leaf/subleaf pairs.

## 4. Response buffer: exactly 16 bytes

| Offset | Size | Field | Encoding |
|---:|---:|---|---|
| 0 | 4 | EAX output | unsigned 32-bit little-endian |
| 4 | 4 | EBX output | unsigned 32-bit little-endian |
| 8 | 4 | ECX output | unsigned 32-bit little-endian |
| 12 | 4 | EDX output | unsigned 32-bit little-endian |

All four values must come from the same single CPUID instruction invocation. The generated sequence must capture/stage EAX, EBX, ECX and EDX before any instruction overwrites one of the four outputs. In particular, EBX must be captured into the response staging area before restoring the caller's nonvolatile RBX.

The API's "atomic result" guarantee means the four fields describe one CPUID invocation and are not mixed across multiple queries. It does **not** promise that the 16-byte memory write is a hardware-atomic transaction against concurrent readers. The caller must not concurrently inspect or mutate the response span during the call.

## 5. Status values (proposal)

| Signed EAX return | Meaning | Response buffer |
|---:|---|---|
| 0 | Success; one CPUID instruction completed and all four outputs were staged/written | fully populated |
| -1 | Invalid request span (null, wrong length, noncanonical address, or checked-range overflow) | unchanged |
| -2 | Invalid response span (null, wrong length, noncanonical address, or checked-range overflow) | unchanged |
| -3 | Native operation could not complete under a future, explicitly defined backend failure condition | unchanged |

Status -3 is reserved for a concrete failure mechanism defined by a later implementation. Do not fabricate a runtime failure path if the instruction-only primitive has no such condition. Until then, return values 0, -1 and -2 are the only defined statuses.

Unsupported or unrecognized CPUID leaves must **not** be rewritten as a Sharnou error merely because the software does not recognize their meaning. This is a raw observation layer; vendor/family/feature interpretation belongs in higher-level provenance-bound profiles. Results remain raw four-register values.

## 6. Span validation and memory ownership

The contract is synchronous, caller-owned, and non-retaining:

1. The caller allocates an 8-byte readable request span and a 16-byte writable response span.
2. Caller guarantees that both spans refer to mapped, accessible memory for the duration of the call.
3. Sharnou validates non-null pointers, exact lengths, canonical x64 address form, and overflow-safe end-address arithmetic before dereference.
4. The runtime does not retain either pointer after return.
5. The runtime performs no allocation, free, reallocation, page-protection change, mapping, or ownership transfer.
6. The response is staged completely before the first response-buffer write.
7. Request-validation failure returns -1 without modifying the response.
8. Response-validation failure returns -2 without modifying the response.
9. A caller that supplies an unmapped or read-only page despite the precondition may still cause an access violation. The current compiler does not implement SEH memory probing. The API must not claim that canonical/range validation proves that an address is mapped or writable.

A later implementation may decide to add a guarded OS-memory-validation boundary. That would require a separate reviewed Windows API/import-table change and is not assumed by this draft.

## 7. Lifetime, concurrency and reentrancy

- Request and response buffers are valid only for the duration of the synchronous call.
- No pointer is retained in global or thread-local storage.
- Each call operates only on its own request and response buffers.
- Concurrent calls are permitted only if callers supply non-overlapping writable response spans and keep request data immutable during each invocation.
- The function must not depend on thread affinity or processor-group state in this milestone. It samples the currently executing logical processor.
- A later multi-processor snapshot API must record processor identity/affinity before and after each observation; that belongs to NC.3C/3F, not this single-call wire contract.

## 8. CPUID and OS-usable feature separation

This wire ABI returns only raw CPUID register values. It does not itself claim that any advertised feature is usable by the current OS.

In particular:
- CPUID-reported feature presence and OS-enabled extended state remain distinct.
- No AVX/AVX-512 usable claim may be inferred from CPUID bits alone.
- XGETBV must remain a separately gated operation requiring the applicable XSAVE/OSXSAVE prerequisites, with XCR0 bit validation.
- The raw output record has no processor-family semantics attached until a separate provenance-bound profile layer consumes it.

## 9. Required tests before freezing

- exact request length 8; reject 0, 7, 9 and very large lengths.
- exact response length 16; reject 0, 15, 17 and very large lengths.
- null request/response pointers.
- 32-bit pattern fidelity for leaf/subleaf inputs including 0xFFFFFFFF and nonzero subleaf.
- exact byte-level little-endian response layout for all four 32-bit patterns.
- prove no output writes on request/response metadata-validation failures.
- prove all four result values correspond to one instruction and are staged before any register restoration.
- test output buffer at accessible memory boundaries and document that inaccessible pages violate the caller precondition unless SEH validation is separately implemented.
- test reentrancy with distinct concurrent request/output buffers.
- test that no OS import was added for the instruction-only path.
- maintain current NC.3A, R2.6, R2.7, Stage 7A, stack-probe, RBX and unwind regression suites.

## 10. Freeze decision

This is a draft ABI design only. It becomes FROZEN only after:
1. NC.3B.3 unwind implementation is qualified, because the adapter is nonleaf and saves RBX.
2. Sharnou Engine identifies the owner of 8-byte/16-byte buffers and provides a real production buffer allocation/lifetime path.
3. The schema, status semantics, checked address rules and malformed-length tests pass on the exact Windows candidate head.
4. No implementation treats a noncanonical or length-valid pointer as proof that the memory is mapped/writable.

Until the freeze record is created, no public API or compiler builtin name is reserved.

## 11. Hard exclusions

- No CPUID or XGETBV opcode emission or execution in this design milestone.
- No public Sharnou Engine integration.
- No per-logical-processor affinity enumeration.
- No CPU vendor/model interpretation or normative ISA claims.
- No external compiler, assembler, linker, C++, C++ wrapper, CMake, or third-party runtime.
- REA remains mandatory for every copied/adapted/redistributed external code/data/documentation item.
- AOCL SimNow mock data remains quarantined; no vendor contact.

Normative E.3.6.5–E.3.6.11 gates remain unchanged and blocked.
