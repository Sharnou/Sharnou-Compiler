# H.4.0-E.3.6.1 — Decoder Source Provenance and Build Feasibility

**Disposition:** `SOURCE_PROVENANCE_PARTIAL_PASS / BUILD_AND_DECODER_QUALIFICATION_BLOCKED`

This is a read-only technical evidence package. It does not contain built decoder binaries or claim any decoder behavior has been qualified.

## What is established

- Immutable upstream Git tag-to-commit identities for iced-x86 1.21.0, Zydis 4.1.1 and Zydis's Zycore 1.5.2 submodule.
- Complete, non-truncated recursive Git tree inventories, with a reproducible SHA-256 digest over a canonical path/mode/type/size/Git-object-ID manifest.
- SHA-256 hashes of selected decoder implementation, build, API-header, Cargo/CMake and license files.
- The exact Windows Server 2025 runner image identity visible in the prior E.3.3 qualification log.
- A documented policy conflict that prevents building the third-party adapters under the current Sharnou toolchain rules.

## What is not established

- SHA-256 of raw GitHub source archive bytes (the connector returned Git tree and selected blob content, not binary archive payloads).
- A locked and fully hashed Rust dependency closure for iced-x86.
- A permitted Rust/C toolchain inventory on the Windows runner.
- Either decoder adapter build, scanner binary identity, golden-vector execution, Stage0 sample execution or normalized semantic agreement.

The package deliberately distinguishes Git-tree inventory manifest SHA-256 from a SHA-256 of a tarball or every source file.
