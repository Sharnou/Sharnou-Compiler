# NC.3C — Windows Processor-Group API Import, PE Linker, and Affinity Boundary

**Status:** ENGINEERING CONTRACT / NOT IMPLEMENTED / NOT WINDOWS-QUALIFIED  
**Baseline:** NC.3B.2 exact code/test/workflow head `60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e`  
**Platform target:** Windows 10 x64 (Sharnou Engine deployment policy)  
**Dependency:** NC.3B.3 unwind qualification and NC.3B.4 wire ABI must be accepted before NC.3G Engine exposure.  
**CPUID state:** NO-GO; NC.3C must not execute CPUID or XGETBV.

## 1. Objective

Add a deliberately bounded Windows processor-group API surface to the existing Sharnou-native PE import/linker/verifier pipeline. Enumerate group topology, identify group-relative logical processors, and qualify a contained affinity operation with guaranteed restoration or explicit failure.

This is an OS API boundary, not a CPU-instruction milestone. All selected imports are documented Kernel32.dll exports. No ntdll.dll import is required.

## 2. Exact proposed API surface

Add these eight imports to the existing EXE Kernel32 API inventory:

| API | Purpose | Prototype |
|---|---|---|
| `GetActiveProcessorGroupCount` | Number of active groups | `WORD WINAPI(void)` |
| `GetActiveProcessorCount` | Active LP count in a group | `DWORD WINAPI(WORD GroupNumber)` |
| `GetLogicalProcessorInformationEx` | Enumerate relationship/group masks | `BOOL WINAPI(LOGICAL_PROCESSOR_RELATIONSHIP, PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX, PDWORD)` |
| `GetCurrentProcessorNumberEx` | Current group and group-relative LP | `VOID WINAPI(PPROCESSOR_NUMBER)` |
| `GetCurrentThread` | Pseudo-handle for calling thread | `HANDLE WINAPI(void)` |
| `GetThreadGroupAffinity` | Read calling thread's group affinity | `BOOL WINAPI(HANDLE, PGROUP_AFFINITY)` |
| `SetThreadGroupAffinity` | Set group affinity and capture previous value | `BOOL WINAPI(HANDLE, const GROUP_AFFINITY*, PGROUP_AFFINITY)` |
| `GetLastError` | Capture error immediately after failed Win32 call | `DWORD WINAPI(void)` |

All eight APIs are exported by `Kernel32.dll`. Add API name/hint/thunk records to the existing Kernel32 import descriptor inventory; do not add another DLL dependency merely to access these functions.

No selected API is imported from `ntdll.dll`. Do not call undocumented Nt/Zw entry points.

## 3. Required Win64 structures

The implementation is x64-only and must use fixed, verified structure layouts. The following layouts are the target contracts, subject to byte-offset assertions in the Windows test harness:

### PROCESSOR_NUMBER — 4 bytes

- Offset 0: Group, WORD.
- Offset 2: Number, BYTE.
- Offset 3: Reserved, BYTE.

### GROUP_AFFINITY — 16 bytes on AMD64

- Offset 0: Mask, KAFFINITY / uint64.
- Offset 8: Group, WORD.
- Offset 10: Reserved[3], three WORD values.
- Reserved values must be zero when constructing a requested affinity.

### PROCESSOR_GROUP_INFO — 48 bytes on AMD64

- Offset 0: MaximumProcessorCount, BYTE.
- Offset 1: ActiveProcessorCount, BYTE.
- Offset 2: Reserved[38].
- Offset 40: ActiveProcessorMask, KAFFINITY / uint64.

### GROUP_RELATIONSHIP payload

For `SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX` with `Relationship = RelationGroup`:

- outer header: Relationship DWORD at offset 0; Size DWORD at offset 4;
- GROUP_RELATIONSHIP payload begins at offset 8;
- MaximumGroupCount WORD at payload offset 0;
- ActiveGroupCount WORD at payload offset 2;
- Reserved[20] at payload offset 4;
- GroupInfo array begins at payload offset 24;
- each AMD64 PROCESSOR_GROUP_INFO is 48 bytes.

Every dynamic record must be bounded by its outer Size. No parser may walk beyond the returned byte count or trust ActiveGroupCount without verifying the enclosing record length. Structure layout is not to be inferred from a 32-bit layout or host-language object packing.

## 4. Read-only topology enumeration contract

1. Call `GetLogicalProcessorInformationEx(RelationGroup, NULL, &requiredBytes)`.
2. Require the documented insufficient-buffer response and capture `GetLastError` immediately.
3. Reject zero, unreasonable, or overflowing sizes; allocate an aligned buffer under a documented maximum.
4. Call again and validate the returned byte count. If topology changes and the buffer is too small, retry a bounded number of times (maximum three total attempts); do not loop indefinitely.
5. Parse every SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX record using its Size field. Reject Size < 8, size overflow, truncated payload, or unknown data that cannot be skipped safely.
6. Require one valid RelationGroup record for the requested group query. Verify ActiveGroupCount <= MaximumGroupCount and enough bytes for every active PROCESSOR_GROUP_INFO.
7. Cross-check ActiveGroupCount against GetActiveProcessorGroupCount and each group's ActiveProcessorCount against GetActiveProcessorCount(group). A mismatch indicates topology drift; retry within the bound, then report PARTIAL/TOPOLOGY_CHANGED rather than fabricating a complete snapshot.
8. Enumerate set bits in ActiveProcessorMask. Do not assume processor numbers are contiguous from zero to ActiveProcessorCount-1. Verify popcount(mask) equals ActiveProcessorCount.
9. Every logical processor is identified by the pair (Group, Number), not by one system-wide ordinal.
10. Preserve raw group masks, counts, API status and topology generation/retry metadata in the test evidence.

The active mask, not a simple processor count, is the authoritative bitset for locating active processor numbers in each group. A processor group contains at most 64 logical processors.

## 5. Affinity qualification and safety boundary

The first implementation must not silently alter the Sharnou Engine's long-lived main-thread affinity.

### Required isolated test protocol

- Run affinity mutation inside a disposable child test process or dedicated disposable worker whose lifetime bounds the state change.
- Obtain the current thread pseudo-handle with GetCurrentThread.
- Capture its original GROUP_AFFINITY using GetThreadGroupAffinity.
- Select one valid active bit and construct a zero-reserved GROUP_AFFINITY for exactly that group/processor.
- Call SetThreadGroupAffinity, requesting the previous affinity output as a second record.
- Immediately call GetCurrentProcessorNumberEx and verify the observed Group and Number match the requested target (bounded retry for scheduler transition only; no false success on timeout).
- Restore the exact pre-mutation affinity captured before the call.
- Re-query GetThreadGroupAffinity and compare mask, group, and all reserved fields.
- Exercise invalid group, empty mask, multiple-bit mask where only one LP is required, inactive bit, and API failure controls.
- If a successful affinity change cannot be restored, mark the test process state compromised, fail the job, and do not continue sampling in that process.

### Windows 11 / Server 2022+ behavior distinction

Microsoft documents a change beginning with Windows 11 and Windows Server 2022: by default, process and thread affinity can span multiple processor groups. GetThreadGroupAffinity reports the thread's primary-group affinity; it is not proof of the complete multi-group CPU-set selection.

The initial production target is Windows 10. Do not claim that saving/restoring one GROUP_AFFINITY record restores a newer OS's complete multi-group default affinity. On newer CI runners, run affinity mutation only in an isolated child process and separately label the result as API/primary-group qualification. Full multi-group default-affinity preservation requires a separately scoped CPU Sets or equivalent policy.

## 6. Sharnou PE importer/linker/verifier changes

The existing standard EXE profile contains four distinct DLL names and 25 named API imports; KERNEL32.dll is already present. NC.3C adds eight API names to that existing DLL dependency.

Required linker behavior:
- preserve every existing legacy IAT RVA used by already-emitted code;
- add the eight new API name/lookup/IAT entries using deterministic checked layout;
- generate import descriptors, thunk arrays, import-by-name records, and null terminators from one declarative manifest;
- check all table arithmetic, section bounds, directory size and alignment before output is committed;
- fail closed if the expanded .idata payload exceeds its configured section capacity;
- do not silently alter the existing 25 function addresses or reassign an old hard-coded call target;
- keep the EXPORTED-1 DynamicLibrary import directory all-zero and its no-import rule unchanged.

Required verifier checks:
- exact expected DLL set remains KERNEL32.dll, USER32.dll, D3D11.dll, DXGI.dll;
- expected named API count becomes 33 (25 existing + 8 new);
- all eight new APIs appear exactly once in the approved import inventory;
- no ntdll.dll descriptor, duplicate unexpected API, ordinal import, unterminated thunk, overlapping table, or out-of-section RVA;
- all old import name and IAT bindings remain identical to the NC.3B.2 frozen reference;
- DynamicLibrary remains no-import.

The standard EXE DLL-file count does not increase: the import change adds API names under the already present KERNEL32.dll descriptor family. Sharnou does not copy or bundle Kernel32.dll.

## 7. Required tests

Minimum suites:
- API manifest schema and prototype/width checks: 16 assertions.
- PE import builder and independent verifier: 20 positives/negative mutations.
- Existing API/IAT preservation: every pre-existing import and IAT RVA unchanged.
- RelationGroup buffer sizing, retry, truncated record, variable Size, and active mask parsing: 20 tests.
- Cross-check of group and active LP counts: positive and injected drift cases.
- Active-mask enumeration with sparse bits, highest bit 63, and count mismatch.
- PROCESSOR_NUMBER and GROUP_AFFINITY layout/offset assertions.
- Set/Get affinity round-trip and failure-restoration tests in isolated process.
- Verify no main Engine affinity modification occurs.
- Exact-head Windows 10 target qualification where a Windows 10 test environment is available; clearly distinguish Windows Server runner evidence from Windows 10 evidence.
- All inherited NC.3A, R2.6, R2.7, Stage 7A, NC.3B.1 and NC.3B.2 suites remain unchanged and pass.

No CPUID/XGETBV instruction is emitted or executed in NC.3C.

## 8. Dependency and API version behavior

The selected APIs are documented for Windows 7 or later; the Sharnou runtime deployment target remains Windows 10 x64. Runtime checks must still handle API failure, zero/insufficient output, process/job restrictions, topology changes, and affinity denial. Missing or denied APIs produce an explicit UNAVAILABLE/PARTIAL result; they must not trigger undocumented fallback APIs.

Windows 11/Server 2022+ multi-group default-affinity behavior is separately labeled and must not be mistaken for Windows 10 behavior.

## 9. REA and DLL policy

- No Windows DLL binary is copied, modified, renamed, bundled, replaced, or redistributed.
- No ntdll.dll import is added.
- Kernel32.dll is an existing operating-system dependency; this milestone extends the Sharnou import table with additional documented Kernel32 APIs.
- External API documentation is a normative reference only; no Microsoft source implementation is copied.
- Record URL, access date, symbol/prototype, minimum supported OS, target DLL, ABI widths, and exact fields used.
- Future Sharnou-owned platform runtime components must have distinct names and transparent provenance; do not impersonate Windows system DLL identities.

## 10. Normative Microsoft references

- GetActiveProcessorGroupCount: https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getactiveprocessorgroupcount
- GetActiveProcessorCount: https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getactiveprocessorcount
- GetLogicalProcessorInformationEx: https://learn.microsoft.com/en-us/windows/desktop/api/sysinfoapi/nf-sysinfoapi-getlogicalprocessorinformationex
- PROCESSOR_GROUP_INFO: https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-processor_group_info
- GROUP_RELATIONSHIP: https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-group_relationship
- GROUP_AFFINITY: https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-group_affinity
- PROCESSOR_NUMBER: https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-processor_number
- GetCurrentProcessorNumberEx: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-getcurrentprocessornumberex
- GetThreadGroupAffinity: https://learn.microsoft.com/en-us/windows/win32/api/processtopologyapi/nf-processtopologyapi-getthreadgroupaffinity
- SetThreadGroupAffinity: https://learn.microsoft.com/en-us/windows/win32/api/processtopologyapi/nf-processtopologyapi-setthreadgroupaffinity
- Processor Groups: https://learn.microsoft.com/en-us/windows/win32/procthread/processor-groups

**Disposition:** NC.3C import/API contract generated. It does not add imports, change compiler code, change affinity, collect processor profiles, or authorize CPUID/XGETBV.
