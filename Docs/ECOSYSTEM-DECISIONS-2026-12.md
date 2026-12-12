# Sharnou Ecosystem Decision Register — 2026-12-12

**Owner disposition:** PENDING. This file records conflicts; it does not choose a winner or change runtime policy.

## DEC-001 — Scene and geometry source/runtime boundary
**Evidence**
- Canonical `Docs/FileFormats.md`: .gltf/.glb are approved 3D scene description/container formats.
- Engine contract and Honour War README/manifests list glTF/GLB runtime scene formats.
- Honour War `SHARNOU_ENGINE_MIGRATION.md` and `ART_PIPELINE.md` say geometry is compiled into an Engine-native representation and reject GLTF/GLB from active runtime delivery.

**Owner decision needed:** Are glTF/GLB approved authored/interchange/bootstrap source containers that are cooked into a Sharnou-native runtime representation, or are they directly consumed as final runtime scene files? Define and version source/intermediate/cooked/final roles.

## DEC-002 — 3D texture and raster roles
**Evidence**
- Canonical FileFormats, IDE Engine contract and product README describe KTX2/KHR_texture_basisu for 3D GPU-facing textures; AVIF for 2D/raster imagery.
- Honour War migration/art pipeline reject KTX2 for runtime visual delivery.
- Engine runtime architecture says AVIF-only albedo; Engine code has KTX2 validation scaffolding and AVIF decode path but no product-wide KTX2 decode/upload qualification was observed.

**Owner decision needed:** Confirm KTX2's status and where transcoding/upload is performed. Keep AVIF scoped to raster/2D visuals unless an explicit format-policy revision is approved.

## DEC-003 — FBX/OBJ and other model source intake
**Evidence**
- Honour War README and project/IDE manifests list FBX/OBJ as source/interchange intake.
- Migration document describes FBX/OBJ as private authoring/interchange.
- ART_PIPELINE says FBX/OBJ are not part of the active generation path and may be archived only.

**Owner decision needed:** Distinguish accepted/preserved intake, registered conversion adapter availability, active authoring source, archived-only reference and final runtime formats. “Accepted” must not imply a converter exists.

## DEC-004 — SPP project schema versions
**Evidence**
- IDE sample uses `sharnou-project/1` (blob `31cb4666202c94d8b20a49fcdc9471bb4fe64764`).
- Honour War's current project manifest uses `sharnou-project/2` (blob `e6f34b36c552c08108f36343a177c6004f970e47`).
- IDE SPP compiler writes `sharnou-bytecode/1`.

**Owner decision needed:** Define supported SPP/project schema versions, migration path, version negotiation, producer/consumer compatibility matrix and fail-closed behavior.

## DEC-005 — Engine/IDE authority and launch model
**Evidence**
- Legacy Engine README/integration and IDE README declare exclusive IDE authoring/runtime control.
- Engine #94 requires SharnouEngine.exe direct launch, Engine-owned workspace/creator/REA and optional IDE; Engine #119 and existing PR #136 document this correction.
- Honour War PR #17 is already the coordinated project-side documentation candidate.

**Owner disposition:** Use the existing Engine #94 target: Engine is the required product entry point; IDE is optional. Review/reconcile existing PRs #133/#136/#17. Do not open duplicate correction PRs. Actual direct Engine launch/workbench remains NOT IMPLEMENTED/NOT QUALIFIED until runtime evidence exists.

## DEC-006 — Compiler pin and C++ Engine route
**Evidence**
- IDE compiler contract pins source commit `352c65e05524d494970b2d8b52b7089d12d19435`.
- Engine #88 inventory requires exact Compiler pin `915ca1cfd9b6bd2644744a6964cdb5319ebf4e67`.
- Engine source is C++ and build script expects `sharnou-cxx.exe`/ `sharnoucc.exe` with C++ CLI.
- Pinned Stage0 is a PowerShell/.NET Sharnou-language bootstrap, not a C++ compiler. No compatible product build route is established.

**Owner disposition:** Keep the existing #83/#88/A4-B/C/D/#89/#76 sequence. Resolve via a Sharnou-owned compatible compiler route or a separately owner-directed native Sharnou Engine port. Never substitute an external compiler.

## DEC-007 — DevAgent packaging and credential boundary
**Evidence**
- Engine #94 targets one required installed/launched application: `SharnouEngine.exe`; integrated REA/workbench/agent services belong inside the Engine product boundary.
- Compiler #14 and PR #228 have older separate DevAgent executable framing.

**Owner disposition:** For the product install/run boundary, DevAgent is an Engine-hosted subsystem named SharnouDevAgent; it is not a separate required user-installed application. The subsystem may use separately constrained internal components only when shipped as part of the Engine package and demonstrably required. Sharnou-IDE remains optional. Local work must function without GitHub authorization. Never request passwords, serial numbers, email addresses, API keys, access tokens or recovery codes in chat or prompts. Optional GitHub connectivity must use a trusted browser/OS authorization flow and protected credential storage.

