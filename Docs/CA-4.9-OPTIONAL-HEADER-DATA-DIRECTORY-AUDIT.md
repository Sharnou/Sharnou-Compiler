# CA-4.9 - PE32+ Optional-Header and Data-Directory Integrity Audit

**Status: EXACT-HEAD WINDOWS AUDIT PASS - GAPS CONFIRMED; AUDIT-ONLY. No verifier repair included.**
Audit PR: [#107](https://github.com/Sharnou/Sharnou-Compiler/pull/107), OPEN / DRAFT / UNMERGED.
Tracking issue: [#102](https://github.com/Sharnou/Sharnou-Compiler/issues/102).
Follow-on repair: [CA-4.9.1 issue #108](https://github.com/Sharnou/Sharnou-Compiler/issues/108).
Branch: `devagent-ca4-optional-header-audit-20261130`; exact tested code head: `f46a5133e8da119aafb0b2476bc21b2b35c90d96`.

## Exact-head Windows qualification

Both full Windows workflows completed SUCCESS on the exact tested head:
- PR [46453628479](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453628479).
- Push [46453612144](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144).

No job steps failed. Both also passed CA-2.2, CA-4.2, CA-4.4, CA-4.6, CA-4.8, H.4.0-B/C/D including real Windows OS unwind, E.1/E.2/E.3.1, original M1-M6 replay, isolated Fix1 replay and the E.3.2 final evidence gate.

## Audit implementation

`Tests/PEVerifier/Test-OptionalHeaderDataDirectoryAudit.ps1` compiles a fresh PE with unchanged Stage0 and invokes the unchanged PE verifier against disposable copies. It captures optional-header byte extent/hash, NumberOfRvaAndSizes, all 16 directory entries, nonzero-directory set, section map, changed offsets, mutant hashes and verifier results. The report binds repository, branch, commit, workflow run/attempt, runner and PowerShell.

Mutation families cover directory count vs physical optional-header slots; half-populated directory pairs; reserved and unsupported nonzero entries; Export overlap/SizeOfImage/overflow/raw-backing cases; Security file-offset boundaries; valid GlobalPointer/Security positive controls; and existing Import/Exception/Base Relocation/IAT bounds. Mutated PE files are never executed. This milestone does not patch compiler or verifier.

## Evidence and results

Artifact [15394504751](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15394504751): 90,501 bytes; ZIP SHA-256 `0d09dc41b94cdeaf0f1fde5c1c7f768562a2472ce53997a259c9f1d1e3fe872e`.

Embedded report `ca4-9-optional-header-data-directory-audit.v1.json`: 74,426 bytes; SHA-256 `98da2a2ed7a79a0fd2aa8f1d4bea05182e32fb1ffd8670d3c56f889f9213aba7`.

- 57 mutations; 41 accepted invalid or Stage0-profile-inconsistent candidates; 8 rejected.
- 2 positive controls accepted; 6 established guard controls rejected with expected diagnostics.
- Zero guard mismatches; zero positive-control failures; 26 assertions.
- Disposition: `OPTIONAL_HEADER_OR_DIRECTORY_GAPS_CONFIRMED`.
- Independent ZIP inspection matched the clean baseline and all 57 mutant PE members to report hashes (58/58, zero mismatches).

Fresh baseline: 7,680 bytes; SHA-256 `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`; AMD64 PE32+; SizeOfOptionalHeader 240 bytes; NumberOfRvaAndSizes 16; 16 physical directory slots; SizeOfImage 0x7000. Nonzero entries: Import (0x3680,0xF0); Exception (0x5000,0x0C); Base Relocation (0x4000,0x0C); IAT (0x3070,0x160).

Compiler/verifier/fixture/test hashes were identical before and after:
- Stage0 compiler: `029976fe8be1022855de2f2fed0cdb9fd1bbae84584fa4e8825017aa0512a906`.
- PE verifier: `69203ceee6b7ad9f672bb4e14503e61399f44ef95e34971cd820d3173c2320ba`.
- Fixture: `6867fae0f86a028fa020488515c716c531247b103c2322e89e16dfb2b781651e`.
- Audit test: `6e946b9e765c5469e2cd415594f4eefb64f350237648f9d35aaeca6cfba87abf`.

## Findings and interpretation

The unchanged verifier accepted:
1. NumberOfRvaAndSizes=17 while SizeOfOptionalHeader physically contains only 16 directory slots.
2. Half-populated address/size pairs outside the already-guarded required-directory entries.
3. Nonzero Architecture (index 7) and Reserved (index 15), although both are reserved/must-zero.
4. GlobalPointer (index 8) with nonzero Size. The valid GlobalPointer shape remains accepted: nonzero RVA with Size=0.
5. Nonzero optional directories outside the observed Stage0 output profile, including Export, Resource, Debug, TLS, Load Configuration, Bound Import, Delay Import and CLR.
6. Export overlap with Import, a range crossing SizeOfImage, 32-bit RVA+size overflow, and an RVA lacking raw-backed section data.
7. Security file offsets beyond EOF and overflowing file-offset+size pairs. The bounded Security file-offset positive control passed.

**Do not generalize every accepted candidate into a universal PE-format prohibition.** Physical slot count, reserved entries, GlobalPointer Size and Security file bounds have direct normative requirements. Some extension-directory cases require structure-specific validation and an explicit Stage0 support policy. The Export/Import overlap case does not authorize a blanket global directory-overlap prohibition.

Microsoft's PE specification states that the data-directory count is variable and must be checked before indexing; Security uses a file offset; Architecture and the final reserved entry must be zero; GlobalPointer Size must be zero; certificate-table entries are contiguous and quadword-aligned, and rounded dwLength values must sum to the directory size. References: [Microsoft PE Format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) and [WIN_CERTIFICATE](https://learn.microsoft.com/en-us/windows/win32/api/wintrust/ns-wintrust-win_certificate).

## Frozen regression references

- E.3.2 Fix1 artifact [15396490234](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15396490234): 120,752 bytes; SHA-256 `2fa3760912b77c1a32660f4795cf25238464e774668818605bd058f230316c12`. Manifest SHA-256 `18be3ce93dcc90fe975e1709f87b4a41299fe53aac39920dcd131bb8146ea8db`; bound to the tested branch/commit/run/attempt; 83 executed / 83 passed / 0 failed / 0 skipped; 44 generated-PE entries and 64 evidence items.
- Original unmodified M1-M6 replay artifact [15395271909](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15395271909): 59,230 bytes; SHA-256 `da634e731f3888f13e13a939a850cb6b44c9d1a7b4186189379d9461337737b2`; 79 executed / 36 passed / 43 failed / 0 skipped. Preserved separately, not replaced by Fix1.

## Next engineering sequence

CA-4.9 is complete as an audit-only milestone. Next is CA-4.9.1 verifier-only repair [issue #108](https://github.com/Sharnou/Sharnou-Compiler/issues/108): validate physical directory slots, reserved entries, GlobalPointer exception, Security file-offset/certificate-table bounds and iteration, explicit Stage0 directory policy, and overflow-safe/raw-backed extents. After that repair is reviewed and Windows-qualified, proceed to CA-4.10 [#103], CA-4.11 [#104], CA-4.12 [#105], then CA-6 [#106].

PR #107 remains OPEN / DRAFT / UNMERGED. No verifier change, default-branch update, merge, baseline promotion or release is authorized by this audit.
