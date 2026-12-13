# Sharnou Ecosystem Decision Register

**Current revision:** 2026-12-12  
**Normative record:** this file. The dated `ECOSYSTEM-DECISIONS-2026-12.md` is retained as the original audit snapshot.  
**Owner disposition:** DEC-001 through DEC-005 and DEC-007 recorded as resolved by the owner's explicit instruction to resolve the four proposed dispositions and the existing Engine-hosted/privacy directions. DEC-006 remains a technical proof gate, not an unresolved format decision.

## DEC-001 — Scene and geometry source/runtime boundary

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

**Disposition**
- `.gltf` and `.glb` are accepted authored, interchange and bootstrap scene/model input containers.
- They are not the final active runtime geometry representation.
- Validated source content is cooked into a versioned Sharnou-native geometry/scene package before production runtime delivery.
- The cook receipt must bind the input file SHA-256, format/schema version, importer version, conversion configuration, output package SHA-256 and source provenance.
- Unknown required glTF extensions, invalid bounds/accessors/indices, unsupported compression and malformed containers fail closed. No silent feature dropping or mutation of source files.
- A source parser or analyzer does not prove a cook pipeline, runtime loader or GPU renderer is implemented.

**Required implementation consequence:** keep glTF/GLB intake support in the asset contract; require the Engine-native cooked-package contract for final runtime delivery. A later owner-approved format version is required to change this boundary.

## DEC-002 — 3D texture and raster roles

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

**Disposition**
- `.ktx2` is the canonical 3D texture input/cook container, including the declared KTX2/Basis Universal texture path where the Engine accepts the relevant encoding.
- Validation, transcoding/format selection, mip handling, resource creation and GPU upload are distinct Engine-owned stages. Each stage must expose a versioned interface and measured/observed result.
- The final runtime package may contain a Sharnou-native or GPU-native cooked texture representation; direct KTX2 runtime sampling is not assumed.
- `.avif` is for raster, 2D and UI imagery. It is not a substitute for 3D material textures, normal maps, roughness/metallic maps or other material inputs.
- Existing KTX2 validation scaffolding and AVIF decode code do not prove a complete KTX2 transcode/upload path. That capability remains NOT QUALIFIED until exact Engine runtime evidence exists.

**Required implementation consequence:** update Engine, IDE and Honour War asset contracts to reflect the input/cook/runtime distinction; keep separate tests for KTX2 parsing, transcode, GPU upload and final rendering.

## DEC-003 — FBX/OBJ and other model source intake

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

**Disposition**
- `.fbx` and `.obj` are conditionally accepted as source/interchange intake formats only when a Sharnou-owned importer adapter is registered, versioned, provenance-aware and independently qualified.
- Intake acceptance is not a claim that an importer exists. No current FBX/OBJ converter or active-generation adapter is established by this decision.
- Until a registered adapter passes its own positive/negative corpus, FBX/OBJ remain preserved/archive/interchange inputs and are not eligible for the active automated asset-generation pipeline.
- They are never final runtime delivery formats under this policy. Accepted imports must cook to the same versioned Sharnou-native geometry package defined by DEC-001.
- The original source is immutable; importer output must carry source/output hashes, adapter identity, settings and diagnostics.

**Required implementation consequence:** registries must distinguish `FORMAT_KNOWN`, `INTAKE_ADAPTER_REGISTERED`, `ADAPTER_QUALIFIED`, `SOURCE_ACCEPTED` and `COOKED_RUNTIME_READY`. These states must not be collapsed.

## DEC-004 — SPP project schema compatibility

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

**Disposition**
- `sharnou-project/2` is the canonical schema for newly created and saved projects.
- `sharnou-project/1` is a legacy import format. It may enter through an explicit, deterministic v1-to-v2 migration path; there is no silent in-place coercion.
- Migration is non-destructive: retain the original v1 input, emit a v2 output and a migration receipt listing source/output hashes, migration implementation version, transformed fields, defaults applied, dropped/unsupported fields (which must cause failure unless explicitly mapped), and warnings.
- Unknown major schema versions fail closed. Consumers must negotiate supported versions and declare their producer/consumer compatibility.
- `sharnou-bytecode/1` is a distinct compiled-bytecode contract; it is not interchangeable with either project schema version.

**Required implementation consequence:** IDE and Engine validators must share the versioned project-schema contract and test v2 native creation, explicit v1 migration, malformed v1, unknown major version, round-trip stability and non-destructive source preservation.

## DEC-005 — Engine/IDE authority and launch model

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

Use the existing Engine #94 product target: `SharnouEngine.exe` is the only required installed/launched product application. Engine owns project selection, workspace, creator workbench, REA and DevAgent subsystem state. Sharnou-IDE is optional. Local workspace operations must function without GitHub authorization. Existing Engine #119, PR #133/#136 and Honour War PR #17 are retained as the correction path; no duplicate correction PRs are to be created. Direct Engine launch/workbench remains NOT IMPLEMENTED / NOT QUALIFIED until exact runtime evidence exists.

## DEC-006 — Compiler pin and C++ Engine build route

**Status:** TECHNICAL PROOF GATE — NOT QUALIFIED

Keep the existing Engine sequence `#140 → #88 → #83 → #223 → #224 → #225 → #89 → #76`. Resolve the PowerShell/.NET Stage0 versus C++ frontend/CLI mismatch using a Sharnou-owned compatible route or a separately directed Sharnou-native Engine port. No external compiler, assembler, linker, build system or SDK substitution. Do not change pins or advance the sequence without exact-head source, ABI, Windows build and executable import evidence.

## DEC-007 — DevAgent product host and credential boundary

**Status:** OWNER DISPOSITION RECORDED — RESOLVED

SharnouDevAgent is an Engine-hosted subsystem, not a separate required installed application. `SharnouEngine.exe` is the product entry point; IDE is optional. Local folder selection, editing, memory, cached research and offline project work must not require signup or GitHub authorization. Never request passwords, serial numbers, email addresses, API keys, access tokens, recovery codes or other personal/secret values in chat, prompts, source, checkpoints or logs. Optional remote GitHub integration must use trusted browser/OS authorization with protected credential storage; credentials must never enter model context.

## Governance and change control

- A disposition in this register defines product policy; it does not prove implementation.
- Every implementation remains independently gated by exact-head source, test and runtime evidence.
- A plan, issue, green policy workflow, static parse or candidate PR is not runtime qualification.
- Cross-repository contract changes must be coordinated, versioned and compared byte-for-byte or structurally as appropriate. Until those implementation PRs are accepted, code/docs that have not been migrated remain recorded as drift against this normative register.
- SHA-256 values are content-integrity evidence only, not owner signatures or qualification by themselves.
