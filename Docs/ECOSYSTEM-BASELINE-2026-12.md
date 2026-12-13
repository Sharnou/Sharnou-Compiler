# DGA-0.1R — Four-Repository Ecosystem Baseline and Contract Reconciliation

**Audit date:** 2026-12-12  
**Mode:** Read-only source, contract, tree and GitHub metadata audit  
**Disposition:** EVIDENCE CAPTURED; DEC-001–DEC-005 AND DEC-007 RESOLVED; ALL 145 CAPTURED OPEN-PR ANCESTRY COMPARISONS COMPLETED; DGA-0.1R TECHNICAL REVIEW ACCEPTED — 2026-12-13  
**Coordinator:** `Sharnou/Sharnou-Compiler`, issue #124  
**Related records:** Compiler #14, #124, #131, #132; Engine #3, #94, #119; IDE #4–#6; Honour War #16

## 1. Executive result

The four-repository source and remote-work inventory is captured against the observed default-branch commits. The recursive Git trees were not truncated. The previously missing branch-divergence gate is now closed: all 145 captured open-PR base/head SHA pairs were compared on 2026-12-13, with 137 ahead, 8 diverged, and zero failed comparisons.

| Repository | Default branch | Exact observed commit | Git tree | Tracked entries | Blob files | Open PRs | Draft PRs | Open issues |
|---|---|---|---|---:|---:|---:|---:|---:|
| Sharnou-Compiler | `Sharnou-Compiler` | `a460d4b5131bd8a7d1cfcb3ff34ae6cd18224fb3` | `67f8cb7255b5e8e6aa986534708040848be6c5a9` | 37 | 29 | 128 | 115 | 80 |
| Sharnou-IDE | `main` | `ae596680806e7534feddd0889150874fb32fee49` | `36f10a6a7775776873776046b0c7e452cea9074f` | 33 | 23 | 3 | 1 | 3 |
| Sharnou-Engine | `main` | `4102ae293b1e9fa2c44e271c3f3b4f425603e924` | `999ff4e3b300dfa7030d80ed354c868fb1158b67` | 63 | 45 | 12 | 7 | 74 |
| Honour-War | `main` | `6608c5607e187f05b39b198eeb595c2e89af595b` | `1cc874c2981384fb5b8e1fbf6248e1f26ee9260e` | 247 | 197 | 2 | 1 | 3 |
| **Total** |  |  |  | **380** | **294** | **145** | **124** | **160** |

The full recursive path/blob inventory is stored in `Docs/ECOSYSTEM-TREE-INVENTORY-2026-12.json`; the complete paginated currently-open issue/PR metadata is stored in `Docs/ECOSYSTEM-REMOTE-INVENTORY-2026-12.json`; `Docs/ECOSYSTEM-BASELINE-2026-12.json` is the index joining them. Each count is a live API observation, not a claim that any open PR or issue is accepted. Open-PR metadata includes head/base branch and SHA; open issue metadata includes the issue number, title, labels and update time.

**No source, test, workflow, project manifest, asset or default branch was modified by the audit.** No workflow was dispatched. Existing PRs and milestones were reused; no duplicate DGA, SIES, Engine or game milestone was created.

## 2. Product architecture decision already defined by existing issue #94

The governing product target in Engine issue #94 is:

- `SharnouEngine.exe` is the only required installed/launched product application.
- The Engine itself owns local project selection/workspace, creator workbench, diagnostics and the integrated REA surface.
- Sharnou-IDE is an optional authoring/migration/review client, not a required parent process, compiler service or runtime controller.
- Opening a local PC folder and doing local work must not require a GitHub connection or account authorization.
- A completed standalone game executable is a separate packaging target and must run without Engine or IDE.
- No external compiler, IDE, SDK, build system, scripting runtime or reverse-engineering program may become an installation prerequisite.

This conflicts with older Engine/IDE/Honour War statements that still designate IDE as the exclusive authoring/runtime controller. Existing corrective/audit work already exists: Engine #119, Engine PRs #133/#136, and Honour War PR #17. The audit retains those rather than opening replacements.

**DevAgent architecture correction:** retain “SharnouDevAgent” as the subsystem/product capability name, but implement it as an Engine-hosted, Sharnou-owned development subsystem integrated into the official Engine package. Do not require a separate user-installed or independently launched `SharnouDevAgent.exe`. Internal worker isolation may use separately constrained Engine-owned components where evidence demonstrates the need, but the official user entry point remains `SharnouEngine.exe`. IDE can expose an optional control/review surface through versioned IPC; it cannot own the Agent's authoritative state or bypass Engine policy.

## 3. Source and capability truth matrix

### 3.1 Sharnou Compiler

Observed baseline: `a460d4b5131bd8a7d1cfcb3ff34ae6cd18224fb3`.

- `AI_START_HERE.md` blob `66f0e623b89e1bdb43da67c5bd60c32e9b825c59` establishes the Sharnou-only toolchain restrictions, bootstrap nature and supported asset-format contract.
- `Stage0/SharnouCompiler.ps1` blob `ee01ef77b068df5d149934fbf463c43b34c54bf3` is a PowerShell/.NET bootstrap compiler. Its source/output interface is `-Source` / `-Output`; it consumes Sharnou source, not C++ translation units. It is not a C++ compiler and not a self-hosted native `SharnouCompiler.exe`.
- `Build.ps1` blob `9e529e491167db17df37e2ea5fc705253ba9cc0a` dispatches Stage0 and the PE verifier for the existing Sharnou examples.
- The current default-head Stage 7A workflow run `47584529189` failed in **Verify source encoding**; the native compiler tests were skipped and zero tests executed. This is a workflow-gate failure, not a compiler test failure. Do not report current-head Stage 7A as a pass.
- Existing DevAgent campaign candidates #42–#52 and the later #54–#64 networking/ABI work are already present. Their statuses and exact refs remain individually pinned in the inventory JSON. These open draft PRs are not integrated by presence alone.

### 3.2 Sharnou IDE

Observed baseline: `ae596680806e7534feddd0889150874fb32fee49`.

- `README.md` blob `c261998f32dab58bfa4ef16e5dc59ce30fe5ada1` describes a PowerShell/SPP controller and an optional native-source compiler bridge. It explicitly says the bridge compiles `.sharnou`, not SPP, C++ Engine sources or a native `SharnouIDE.exe`.
- `src/SharnouIDE.ps1` blob `a56104e0b8812b94babdcd9a0d6193a443c3cb9b` is a PowerShell command controller, not a demonstrated native IDE application.
- `src/Compile-Spp.ps1` blob `7ed97ebdb58abde78571e470e5a7ac6d5e8344fd` is a small line-oriented SPP command parser/JSON bytecode writer, not a general project compiler.
- The example SPP source contract is `sharnou-project/1` (`protocol/honour-war.spp.json`, blob `31cb4666202c94d8b20a49fcdc9471bb4fe64764`), whereas Honour War's current project manifest is `sharnou-project/2` (blob `e6f34b36c552c08108f36343a177c6004f970e47`). This is a version/shape compatibility discrepancy requiring explicit migration and compatibility behavior.
- `engine/sharnou-engine.contract.json` blob `a6fae83ba8652c2607f9ab67c0203b66bb9c4c2d` supports glTF/GLB, KTX2 and AVIF roles, but the IDE README describes GLB/GLTF as rejected Honour War runtime assets. The bridge searches configured runtime paths but the audit has not proved a trusted hash/version-bound runtime selection or real native IDE executable.

### 3.3 Sharnou Engine

Observed baseline: `4102ae293b1e9fa2c44e271c3f3b4f425603e924`.

- `src/SharnouEngine.cpp` blob `41eed35c2f676d9e65d2b7184718728264ea1243` is C++ source using Windows, D3D11, DXGI, D3DCompiler, DirectXMath, COM smart pointers, standard C++ containers/filesystem/threads, shader compilation, vertex/index buffers, glTF bootstrap intake and KTX2 validation.
- `toolchain/build-sharnou-engine.ps1` blob `506b9595b817e90e5ba48b12d05fcd3d90451547` expects `sharnou-cxx.exe` / `sharnoucc.exe` and a C++-style CLI (`--target`, `--entry`, `--output`).
- The pinned Stage0 compiler is a narrow Sharnou-language PowerShell bootstrap accepting `-Source` / `-Output`; there is no demonstrated C++ frontend or compatible CLI route. This is a source-language and build-contract mismatch, not merely a missing executable.
- `SHARNOU_IDE_INTEGRATION.json` blob `ccf881f1e76621372a9bb6d2e904308fc2b68f6e` still declares exclusive IDE authority. Engine issue #94 establishes the later desired Engine-first/direct-launch contract; Engine issue #119 and PR #136 already record the required reconciliation.
- Engine policy run `48676429092` passed its policy job, not an Engine product build or runtime qualification.
- Engine B2/B3 PRs #137/#138 have bounded exact-head Windows test evidence for the 17 ordinary Stage0 builtins. B2 includes D3D11 clear/present; it does not prove geometry rendering. B3 DLL/EXE fixture evidence does not prove general FFI, callbacks, aggregates, general COM, project-root security or the full Engine build. Their candidate artifacts do not replace `SharnouEngine.exe`.

### 3.4 Honour War

Observed baseline: `6608c5607e187f05b39b198eeb595c2e89af595b`.

- `README.md` blob `f36e31dca601fb7ed33e1890963b73703ffde912` describes glTF/GLB and KTX2 as 3D scene/texture roles and AVIF as raster/2D; FBX/OBJ are described as source/interchange inputs.
- `SHARNOU_ENGINE_MIGRATION.md` blob `85e43838c9629c1492fb6beda7456d34cc81278f` says geometry is converted to an Engine-native representation and explicitly rejects glTF/GLB/KTX2 from active runtime visual delivery.
- `ART_PIPELINE.md` blob `9702d9c58de4bfc887cf2d277acb1257085421ef` also rejects glTF/GLB/KTX2 runtime delivery and says FBX/OBJ are not active generation inputs.
- `Tools/SharnouIDE/sharnou-ide-engine.integration.json` blob `ad8d5fb288676eb3d4bf352c69f08ab39bd42406` and `Engine/SharnouEngine/sharnou_engine.json` blob `5a6feb20b81c001b42f5a6d6c37df8ef05cbe03f` describe the glTF/GLB + KTX2 + AVIF split and an exclusive IDE stack.
- `Engine/SharnouEngine/SHARNOU_FORMAT_SYNC.json` blob `1aaeb2a85ea992dcf91307e316b56cb8dedfed99` records older upstream Engine/IDE inspected heads (`45c50ac...` and `d98f24d...`), not the current audited heads; its provenance pins are stale.
- `Complete-Runtime.ps1` blob `1eaa37cb6c11e0125107183a40793d50859de036` orchestrates PowerShell and Python scripts before invoking the IDE build route. It is not evidence that the C++ Engine compiler mismatch is resolved or that the final Engine/game executable exists.

## 4. Canonical contracts and owner-decision register

### 4.1 Shared file formats

`Docs/FileFormats.md` is byte-identical in all four repositories: Git blob SHA `8947f4f3b0231a9662cc45dcfd4263f3a700a98f`.

It assigns:
- `.gltf` / `.glb`: interoperable 3D scene/model description/container;
- `.ktx2`: GPU texture container;
- `.avif`: image/UI visual format.

It also requires strict JSON for native project formats, project-root path containment, SHA-256 for external binary assets, and consumer-side fail-closed validation. It forbids silently rewriting/repairing/converting during validation. A future change to this canonical mirrored file must be one coordinated four-repository change with byte-for-byte comparison.

### 4.2 Recorded owner dispositions and remaining technical gate

| Decision | Current disposition | Normative result |
|---|---|---|
| DEC-001 — Scene/geometry boundary | OWNER DISPOSITION RECORDED — RESOLVED | glTF/GLB are authored/interchange/bootstrap inputs; validated content is cooked into a versioned Sharnou-native geometry package. Direct final-runtime glTF/GLB delivery is not the policy. |
| DEC-002 — 3D texture/raster boundary | OWNER DISPOSITION RECORDED — RESOLVED | KTX2 is the canonical 3D texture intake/cook container with explicit Engine validation/transcode/resource/GPU stages; AVIF is for raster/2D/UI and is not a 3D material substitute. |
| DEC-003 — FBX/OBJ intake | OWNER DISPOSITION RECORDED — RESOLVED | FBX/OBJ are conditional source/interchange intake only when a Sharnou-owned importer is registered and independently qualified. No importer is currently established; no FBX/OBJ runtime delivery. |
| DEC-004 — SPP project schema | OWNER DISPOSITION RECORDED — RESOLVED | sharnou-project/2 is canonical for new projects; v1 requires explicit deterministic non-destructive migration; unknown major versions reject; no silent coercion. sharnou-bytecode/1 remains separate. |
| DEC-005 — Engine/IDE authority | OWNER DISPOSITION RECORDED — RESOLVED | Engine #94 governs: SharnouEngine.exe is the required product host, DevAgent Engine-hosted, IDE optional. Runtime remains NOT QUALIFIED until actual evidence. |
| DEC-006 — Compiler/C++ Engine route | TECHNICAL PROOF GATE — NOT QUALIFIED | Preserve #140 → #88 → #83 → #223 → #224 → #225 → #89 → #76. Resolve through Sharnou-owned tooling; no external compiler substitution. |
| DEC-007 — DevAgent host/privacy | OWNER DISPOSITION RECORDED — RESOLVED | Engine-hosted subsystem; local/offline use does not require GitHub authorization or signup; no credential/personal-secret prompts. |

The owner asked that the four proposed DEC-001–DEC-004 dispositions be resolved and fixed. Those exact dispositions are now recorded in the canonical `Docs/ECOSYSTEM-DECISIONS.md` and the dated `Docs/ECOSYSTEM-DECISIONS-2026-12.md`. A decision defines the contract; it does not establish that its importer, migration, texture pipeline or runtime has been implemented or qualified.


## 5. Dependency and qualification graph

The following graph consolidates existing work. It deliberately does not create replacement issues.

```mermaid
flowchart TD
  A["DGA-0.1R #124\nFour-repository baseline + owner decision register"]
  B["DGA-0.2 PR #43\nDeterministic campaign/DAG/evidence validator"]
  C["DGA-0.3 PR #44\nDurable journal/checkpoint/restart"]
  D["DGA-0.4 PR #45\nRead-only GitHub/Actions/artifact metadata"]
  E["DGA-0.5 PRs #46-#50 + #52\nModel/tokenizer/search; real inference still blocked"]
  F["DGA-0.6\nStaging patch + validation + rollback"]
  G["DGA-0.7 / #18, #24, #25\nSecure process broker + R5"]
  H["DGA-0.8 / #227\nSpecialists + independent reviewer"]
  I["DGA-0.9\nScheduler + isolated branches + draft PRs"]
  A --> B --> C --> D --> E
  E --> F
  C --> H
  D --> H
  E --> H
  F --> I
  G --> I
  H --> I

  P["Engine parent #94\nEngine-hosted workbench/REA/DevAgent"]
  W["#101 Workspace/checkpoint"]
  S["#102 Permission/sandbox/audit"]
  GH["#103 Optional GitHub integration"]
  AI["#104 Native local inference"]
  MEM["#105 Project memory/provenance"]
  WEB["#106 Web research"]
  PLAN["#107 Natural-language/image planner"]
  CODE["#108 Sharnou code authoring"]
  AS2["#109 2D asset generation"]
  AS3["#110 3D asset generation"]
  VFX["#111 VFX/animation"]
  AUD["#112 Audio"]
  ORCH["#113 Task orchestrator"]
  PRE["#114 Preview/hot reload"]
  PACK["#115 Standalone game packaging"]
  QA["#116 Gameplay/visual/perf QA"]
  DEMO["#117 Honour War vertical slice"]
  UX["#118 Creator workbench"]
  P --> W
  P --> S
  W --> GH
  S --> GH
  W --> MEM
  AI --> MEM
  AI --> PLAN
  WEB --> PLAN
  MEM --> PLAN
  AI --> CODE
  PLAN --> CODE
  AI --> AS2
  AI --> AS3
  AS3 --> VFX
  AI --> VFX
  AI --> AUD
  GH --> ORCH
  W --> ORCH
  S --> ORCH
  AI --> ORCH
  MEM --> ORCH
  WEB --> ORCH
  CODE --> ORCH
  AS2 --> ORCH
  AS3 --> ORCH
  ORCH --> PRE
  ORCH --> DEMO
  PRE --> DEMO
  PACK --> QA
  DEMO --> QA
  W --> UX
  S --> UX

  R["Engine build chain #140 → #88 → #83 → #223 → #224 → #225 → #89 → #76"]
  PACK -. requires qualified Engine/compiler route .-> R
  CODE -. compiler contract dependency .-> R
```

### 5.1 Existing DGA campaign sequence

- **DGA-0.1R #124:** four-repository inventory, dependency graph, recorded DEC-001–DEC-005/DEC-007 dispositions and exact ancestry for all 145 captured open PRs are present in the reviewed evidence package. DEC-006 remains a separate technical proof gate.
- **DGA-0.2 issue #229:** new universal ecosystem campaign schema, canonical serializer, DAG/evidence validator and typed workload adapters. This is distinct from **DGA-GFX-0.2 PR #43**, which remains the GFX-specific validator/planner and must be preserved as an adapter. Do not duplicate its specialized rules.
- **DGA-GFX-0.3 PR #44:** existing append-only journal/checkpoint/restart primitive. It is not an authenticated service boundary.
- **DGA-GFX-0.4 PR #45:** existing read-only GitHub REST adapter. It does not implement write operations and has not independently downloaded/hashed artifact ZIP contents or completed a live API round-trip qualification.
- **DGA-GFX-0.5 PRs #46–#50 and #52:** model metadata, tensor-header and tokenizer/search references; they do not establish a local transformer inference runtime. Pinned model/tokenizer/config artifacts remain incomplete/unqualified.
- **DGA-0.6:** staging patch/validation/rollback is already in the #14/#42 campaign plan; no separate accepted implementation exists in this audit.
- **DGA-0.7:** process broker and full Phase 2B.8/R5 security acceptance. PR #18/#24 are candidates; issue #25 records outstanding R5 service/identity/IPC/journal/recovery gates.
- **DGA-0.8R #227:** separately implemented read-only reviewer. It is GENERATED / NOT STARTED; it cannot yet satisfy Engine #140.
- **DGA-0.9:** scheduler/isolated draft-PR writer; existing campaign contract. Do not enable until its exact predecessors qualify.

### 5.2 Engine-owned integrated workbench/Agent sequence

Reuse Engine #94 and existing #101–#118:
- #101 workspace/checkpoint and rollback; #102 policy/sandbox/audit are foundational.
- #103 GitHub integration depends on #101/#102 and remains optional; it must not block local-folder work.
- #104 local intelligence depends on a proven Sharnou-native executable/inference route; #105 project memory depends on #101/#104.
- #106 web research can build source acquisition/provenance separately; AI synthesis depends on #104.
- #107 planner depends on #104–#106; #108 code authoring requires compatible Sharnou source/compiler/Engine APIs.
- #109/#110 assets, #111 VFX, #112 audio are separate qualified subsystems, not generated merely by a plan.
- #113 orchestration consumes accepted tools/permissions; #114 preview depends on a qualified runtime; #115 packaging depends on compiler/Engine closure; #116 QA depends on a playable demo/game; #117 vertical slice aggregates the accepted game systems; #118 UI/workbench consumes backend contracts.

### 5.3 SIES / truth audit sequence

Retain Compiler #131/#132, Engine #3/#119, IDE #4/#5/#6 and Honour War #16. IDE #5 is IN PROGRESS / review pending; IDE #6 depends on #5 acceptance. Engine #119 is an existing ready audit for direct launch and source-truth; Honour War #16 is the existing owner-decision register for game asset/build provenance.

### 5.4 Engine product build chain (unchanged)

`#140 → #88 → #83 → #223 → #224 → #225 → #89 → #76`

#140 is DEFER pending an actually qualified distinct reviewer; #88 remains DEFER; #83 remains IN PROGRESS/NOT ACCEPTED; #223–#225 remain separate compiler capability gates; #89 is BLOCKED; #76 is BLOCKED. No A3 start, A2 promotion or product build is inferred from this inventory.

## 6. Evidence and execution classification

| Evidence | Exact identity | Observed result | What it does not prove |
|---|---|---|---|
| Compiler default workflow | Run `47584529189`, head `a460d4b...` | Source-encoding check failed; compiler tests skipped; 0 tests executed | Not a compiler runtime failure and not Stage 7A qualification |
| IDE default workflow | Run `44575026417`, head `ae59668...` | Policy workflow SUCCESS | Not a native IDE executable |
| Engine default workflow | Run `48676429092`, head `4102ae2...` | Policy workflow SUCCESS | Not an Engine product build, geometry render or hardware-GPU proof |
| Honour War stack workflow | Run `44178026612`, head `6608c56...` | Stack validation SUCCESS | Not a GameName.exe/HonourWar.exe gameplay runtime |
| Honour War IDE policy workflow | Run `44178026603`, same head | IDE stack policy SUCCESS | Not product runtime evidence |
| DGA-GFX-0.2 candidate | Run `46148716994`, head `9db8279...` | Candidate workflow SUCCESS | Not accepted/integrated universal DGA campaign validator |
| DGA-GFX-0.3 candidate | Run `46159996294`, head `dba4e40...` | Candidate workflow SUCCESS; PR body records 23/23 | Not an authenticated journal service or production Agent |
| DGA-GFX-0.4 candidate | Run `46165733085`, head `4854813...` | Candidate workflow SUCCESS; PR body records adapter 49 + journal 30 | Not Git writes, artifact-payload independent audit or secure production credentials |

Engine B2/B3 results are bounded test fixtures on open candidates #137/#138. They prove only their described fixed builtin cases. The B2 D3D11 clear/present case is not geometry drawing. The product Engine C++ source/build incompatibility remains.

## 7. Credential and privacy operating rule

No password, serial number, email address, API key, access token, recovery code or other personal/secret value is required for this DGA audit. None should be requested in a chat, prompt, source file, manifest, checkpoint or log.

The Engine must work locally and offline without GitHub authorization. GitHub is an optional remote integration. When the owner enables it, authorization should use the trusted GitHub/browser/OS flow and narrowly scoped permissions; secrets must remain in the protected platform credential store and must never be pasted into a chat or exposed to the model. Disabling remote access must not disable local project creation, editing, memory, research-cache replay or development.

## 8. Outstanding gates and next action

The four owner-review dispositions have been recorded:
- DEC-001 through DEC-004: resolved in the normative register.
- DEC-005 and DEC-007: resolved by the already established Engine #94 and local-first/no-credential product direction.
- DEC-006 remains a technical proof gate, not a format-policy decision. Its existing Compiler/Engine build sequence remains unchanged.

The remaining DGA-0.1R gate is final review of the complete evidence package and its deterministic manifest/schema/migration map on the existing PR #228 branch. Do not claim Windows or full JSON Schema 2020-12 qualification from the static structural checks performed during preparation.

**Next milestone:** DGA-0.2 universal ecosystem campaign contract and validator is now tracked by [Compiler issue #229](https://github.com/Sharnou/Sharnou-Compiler/issues/229). The new issue is not the same as GFX PR #43. PR #43 remains the specialized GFX validator and will be imported via the typed adapter. DGA-0.2 implementation remains PLANNED / NOT STARTED; its exact-head Windows PowerShell acceptance is mandatory.

Independent existing tracks may continue within their own scopes; there is no blanket development stop. Applying patches, invoking build/test processes, autonomous remote writes, merge and release remain blocked by the relevant DGA-0.6/DGA-0.7/security gates.


## 9. Change and test accounting

- Read-only source, Git tree and GitHub issue/PR metadata inventory; 4 full recursive Git trees, 380 entries, 294 blobs; none truncated.
- Live remote inventory: 145 open PRs (124 draft) and 160 open issues across the four repositories.
- No source/build/test/asset/workflow/default-branch mutation.
- No workflow dispatch, native build, runtime launch, product installation or test execution performed by this audit.
- Documentation/report/snapshot records are placed on the existing DevAgent plan branch within PR #228; PR remains draft/unmerged and CI is not run unless a future non-skip implementation candidate requires it.


### Live remote inventory refresh — 2026-12-12

All four repositories' open-PR endpoints and paginated issue endpoints were re-fetched for the 2026-12-12 snapshot. The post-creation refresh contains 145 open PRs (124 draft) and 160 open issues (Compiler 80, IDE 3, Engine 74, Honour War 3). The earlier 159-issue / Compiler-79 count is retained only as the pre-#229 historical snapshot and is superseded. PR/issue rows are sorted by number and retain the captured base/head refs, SHAs, labels and update timestamps. The recursive tree inventory remains complete at 380 entries / 294 blobs with `truncated=false` for every repository. No source, workflow, build, test, runtime, merge or default-branch action was performed by the audit.


## 10. Branch, release, workflow and artifact provenance

The remote inventory was extended to include all repository branch refs, published releases, and the latest 20 default-branch workflow-run metadata records per repository:

| Repository | Branches enumerated | Published releases | Default-branch workflow runs recorded |
|---|---:|---:|---:|
| Sharnou-Compiler | 158 | 1 | 20 |
| Sharnou-IDE | 6 | 0 | 20 |
| Sharnou-Engine | 56 | 0 | 20 |
| Honour-War | 3 | 0 | 20 |
| **Total** | **223** | **1** | **80** |

The Compiler branch list required two pages (100 + 58); the other repository branch listings were each complete on one page. The only published release returned by the four release endpoints is Compiler `v0.2.0-R25-R4`; IDE, Engine and Honour War returned no published releases. All branch names and tip commit SHAs, release metadata and workflow run IDs/status/head SHAs/URLs are retained in the remote-inventory JSON.

Eight selected baseline/candidate workflow runs were checked through both the run-details and per-run artifact endpoints: Compiler #47584529189, IDE #44575026417, Engine #48676429092, Honour War #44178026612 and #44178026603, and DGA-GFX candidate runs #46148716994, #46159996294 and #46165733085. Each returned **zero workflow artifacts**. Consequently, there are no artifact IDs or artifact digests available for these runs and no binary payload was independently downloaded or hash-verified. The workflow conclusions remain limited to the stated run/job result; they are not product build/runtime evidence.

The remote inventory records exact PR base/head branch names and commit SHAs for all open PRs. On 2026-12-13, the GitHub compare-commits API was run against every captured immutable base/head pair: **145/145 completed, zero failed**. Results: 137 ahead (head ahead with no base-only commits) and 8 diverged. Per-PR ahead_by, behind_by, comparison SHAs and status are stored in the remote-inventory JSON. This is ancestry evidence only; it does not establish mergeability, review approval, or acceptance. The GitHub mergeable field remains a separate metadata property.


### Exact branch-ancestry comparison — 2026-12-13

The prior review's only blocking gap was the missing ahead/behind comparison for every inventoried open PR. That operation is now complete against the exact immutable commit pairs captured in the 2026-12-12 remote inventory.

| Repository | Open PR pairs compared | Head ahead of base (behind = 0) | Diverged (behind > 0) | Compare failures |
|---|---:|---:|---:|---:|
| Sharnou-Compiler | 128 | 120 | 8 | 0 |
| Sharnou-IDE | 3 | 3 | 0 | 0 |
| Sharnou-Engine | 12 | 12 | 0 | 0 |
| Honour-War | 2 | 2 | 0 | 0 |
| **Total** | **145** | **137** | **8** | **0** |

The eight diverged PRs are:

| PR | Title | Ahead | Behind |
|---|---|---:|---:|
| Compiler #197 | NC.3B.4C.3.2.1 — Transfer Preconditions and Windows x64 ABI Contract | 21 | 1 |
| Compiler #159 | NC.3C — Windows processor-group API and import boundary | 2 | 11 |
| Compiler #157 | NC.3B.3A — Function-owned failure paths and unwind-safe code layout | 44 | 11 |
| Compiler #156 | NC.3B follow-on roadmap — unwind, wire ABI, CPUID gates and platform runtime | 1 | 11 |
| Compiler #85 | CA-2.1: Reproduce frontend recursion-depth failures on Windows | 7 | 1 |
| Compiler #72 | H.4.0-E.2: Windows real-archive provenance and comparison | 56 | 2 |
| Compiler #24 | Add durable per-execution ACL journal and crash recovery | 284 | 2 |
| Compiler #22 | Correct AppContainer probe and output-cap test sequence | 5 | 3 |

Every result records the exact base SHA, head SHA, status, ahead_by, behind_by, and total head-only commit count on its PR record. No ahead/behind values are inferred from branch names. The comparison does not itself approve, synchronize, merge, or qualify any PR; the eight diverged candidates remain individually subject to their own branch synchronization and review requirements.

**Self-reference handling for PR #228:** immediately before this evidence refresh, live PR metadata supplied head 748f64a09eb205ec1fb2d269c068c25abf343b24 and base a460d4b5131bd8a7d1cfcb3ff34ae6cd18224fb3; their comparison was ahead_by=97, behind_by=0. The inventory pins that exact pre-refresh pair. Updating PR #228 to add this evidence necessarily advances the same branch, so the recorded comparison is explicitly historical and immutable rather than falsely presented as the post-commit live branch tip.


Provenance and retrieval limits:
- Source: GitHub REST API through the connected GitHub integration. Repository/issue/PR snapshot: 2026-12-12. Exact base/head commit comparisons: 2026-12-13. Per-record `updated_at`, branch SHA, workflow run ID and canonical URL are retained where available.
- Exact retrieval minute and connector build/version are not exposed by the integration and are therefore not invented.
- Workflow artifact payloads are NOT DOWNLOADED; selected runs returned zero artifacts.
- All 145 captured PR base/head pairs have completed ancestry comparisons; no comparison failed. The comparison set is pinned to the recorded immutable SHAs, not treated as a fresh re-fetch of all branch refs on the comparison date.
- The remote inventory is complete for the returned open PR/issue pages, branch listings and release endpoint results. The latest-20 workflow list is a bounded recent-history view, not a claim that every historical run was enumerated.

Exact UTF-8 content SHA-256 digests for the report, decision register, tree inventory and remote inventory are stored in `Docs/ECOSYSTEM-BASELINE-2026-12.json`, alongside their Git blob SHAs. Git object identity and SHA-256 content integrity are separate values. SHA-256 is integrity evidence, not an owner signature or approval.


## 11. Owner dispositions, universal campaign contract and static checks

### 11.1 Decisions resolved

The normative register and dated snapshot now contain explicit dispositions for DEC-001–DEC-004. DEC-005 and DEC-007 are recorded as resolved. DEC-006 remains an evidence-gated technical issue. Implementation consequences are stated in each decision: native cooked geometry, KTX2 3D texture path, conditional FBX/OBJ importers, and explicit non-destructive sharnou-project/1 to /2 migration.

### 11.2 Universal portfolio campaign artifacts

The existing PR #228 evidence branch now includes:
- `Docs/ECOSYSTEM-DECISIONS.md` — canonical normative register.
- `Docs/ECOSYSTEM-DECISIONS-2026-12.md` — dated decision snapshot.
- `Projects/DevAgent/EcosystemCampaign.v1.json` — universal campaign manifest with four exact repository pins, eleven DGA milestones, seven decisions, GFX/Pixel Art/Hybrid 2.5D/Engine-IDE-Honour War workload adapters and fail-closed global policy.
- `Schemas/DevAgent/EcosystemCampaign.v1.schema.json` — strict JSON Schema 2020-12 contract with closed objects and bounded identifiers/collections.
- `Docs/ECOSYSTEM-CAMPAIGN-MIGRATION.md` and dated counterpart — explicit lossless mapping from the existing GFX campaign.
- `Docs/SHARNOUDEVAGENT-PORTFOLIO-AND-INDEPENDENT-REVIEWER-PLAN.md` — retained dependency map and independent execution tracks.

### 11.3 Static contract checks performed

- Manifest and schema parse as JSON.
- A bounded structural pass checked required fields, types, enums, consts, patterns, array bounds, unique values and rejection of undeclared properties.
- All eleven DGA milestone IDs are unique; all DGA dependencies resolve; deterministic topological ordering succeeds with no cycle.
- The GFX adapter ID list matches the source campaign's eleven IDs exactly and pins the source manifest blob, source schema blob and PR #43 head.
- The source GFX campaign's continuous-improvement policy and its physical-GPU gates are explicitly retained.
- Pixel Art and Hybrid 2.5D each have six separate planned, unqualified milestones.

**Not run:** a full standards-complete JSON Schema 2020-12 implementation, Windows PowerShell 5.1 tests, a live adapter round-trip execution, workflow dispatch, product build, native runtime or GPU capture. Those are part of DGA-0.2/individual runtime acceptance and must not be reported as PASS.

### 11.4 New universal DGA-0.2 tracking record

[Compiler issue #229](https://github.com/Sharnou/Sharnou-Compiler/issues/229) tracks the universal schema/serializer/DAG/evidence validator. It explicitly reuses PR #43 as a GFX-specific adapter rather than duplicating the GFX implementation. It is OPEN / PLANNED / NOT STARTED. Existing PRs #42–#52, #53–#64, #18/#24 and reviewer issue #227 remain retained.


### Post-creation remote-inventory refresh

The universal DGA-0.2 tracking issue #229 was created after the original 159-open-issue snapshot. The full paginated open-issue inventory was refreshed again and now contains **160 open issues** (Compiler 80, IDE 3, Engine 74, Honour War 3). The remote inventory JSON includes issue #229 and its current update timestamp. Open PR totals remain 145 (124 draft). This is a post-creation refresh; the initial 159 count is retained only as historical snapshot context.


## 12. Cross-repository contract correction candidates — 2026-12-12

The owner-approved source-to-cooked asset boundary and SPP v2 policy are now represented consistently in four existing review branches; no new PRs were opened:

| Repository | Existing candidate | Branch | Current HEAD | Status | Changed files |
|---|---:|---|---|---|---:|
| Compiler | #228 | `devagent/portfolio-reviewer-and-resume-plan-20261212` | Pre-refresh comparison input 748f64a09eb205ec1fb2d269c068c25abf343b24; later documentation commits advance this self-referential branch | OPEN / DRAFT / UNMERGED | 16 |
| Honour War | #17 | `docs/optional-ide-standalone-game-contract` | `964e3844d08f7c09d3bb908171ced680860002a8` | OPEN / DRAFT / UNMERGED | 12 |
| IDE | #7 | `docs/optional-authoring-client-contract` | `a7fab23cd8a2148a35e375293abb24ab77b0dc52` | OPEN / DRAFT / UNMERGED | 5 |
| Engine | #139 | `fix/runtime-architecture-truth-20261212` | `3c61e778a9cad8de80ab65aa746425fcd4bc3f8e` | OPEN / UNMERGED | 9 |

All four candidate `Docs/FileFormats.md` copies have identical Git blob SHA `3309d7b41b1b540eef384592673509b9a8a88242`. These are coordinated PR candidates, not merged default-branch policy. Review/merge must be coordinated; no default branch was modified.

The Honour War optional IDE coordinator and compatibility-named AVIF policy script were rewritten to validate registered source adapters, the cooked geometry/texture boundaries and SPP v2/v1 migration policy. The IDE README no longer claims any file format is accepted or automatically converted without a registered, qualified adapter. The Engine policy script and Windows workflow text were adjusted to describe source/cook roles rather than assert final runtime support.

### Confirmed remaining implementation drift

- Engine C++ `src/asset/AssetFormatPolicy.hpp` remains unchanged and currently classifies glTF/GLB and KTX2 as runtime assets. This is a confirmed mismatch against DEC-001/DEC-002.
- No complete production glTF/GLB cook pipeline is qualified.
- No complete KTX2/Basis transcode, GPU resource upload/fence or cooked texture publication is qualified.
- No FBX/OBJ importer is established.
- No deterministic non-destructive `sharnou-project/1` to `sharnou-project/2` migration implementation is qualified.
- The Compiler/Engine C++ build-route proof remains under #83/#88/#89/#76.

Existing implementation gates are retained: Engine #69/#129 for source/geometry intake, Engine #72 for KTX2/AVIF/GPU streaming, IDE #5/#6 for SPP/IDE audit and Honour War #16 for game-contract/provenance reconciliation. No duplicate issue was created.

No PowerShell execution, Windows CI, product build, asset cook, project migration, native runtime or GPU test was run for these candidate changes. All four PRs remain unmerged and must be reviewed against their actual diffs before any acceptance.


**Self-referential branch pin note:** Compiler PR #228 contains this report, its index and the remote inventory. Any commit that refreshes those files advances PR #228's own head. Therefore the evidence package deliberately does not claim a fixed current SHA for PR #228; fetch its live head from GitHub metadata at review time. The current live metadata observed immediately before this final evidence refresh was `d33c7cb0f5f03142c3261e589be9aea81a591bd9`, which will advance when this report/index update is committed. The other three cross-repository PR head SHAs are fixed in the table snapshot because those branches do not contain this report.
