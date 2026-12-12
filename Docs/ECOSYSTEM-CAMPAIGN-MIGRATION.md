# Ecosystem Campaign Migration Map — DGA-0.1R / DGA-0.2

**Status:** contract map generated; adapter implementation and round-trip qualification remain DGA-0.2 work.  
**Source adapter:** `Projects/DevAgent/GfxCampaign.v1.json` on `devagent-gfx-campaign-planner-20261128`, Git blob `0797f2923ef2daf51d2ee6339111ab2ece7bf381`.  
**Source PRs:** #42 (campaign contract), #43 (GFX-specific validator).  
**Target contract:** `Projects/DevAgent/EcosystemCampaign.v1.json`, schema `Schemas/DevAgent/EcosystemCampaign.v1.schema.json`.

## 1. Migration principle

The ecosystem campaign is the portfolio-level envelope and dependency authority. The existing GFX campaign remains a specialized workload adapter. Migration is additive and lossless: it must not rewrite, flatten, remove, reinterpret or weaken the GFX manifest's milestone graph, path allowlists, evidence gates, physical-GPU requirements, owner-decision gates or hard stops.

The universal schema does not replace the GFX schema. The adapter validates both layers:
1. Universal portfolio contract — repository/workload/milestone identity, cross-repository dependencies, evidence classes, global policy and scheduler boundaries.
2. GFX-specific contract — every existing graphics field and rule, using the existing GFX schema and validator.

## 2. Existing GFX milestone identity mapping

All eleven source IDs are preserved exactly:

| Source GFX ID | Portfolio adapter ID | Source dependency edges | Existing PR link |
|---|---|---|---|
| GFX-0.1 | GFX-0.1 | none | #39 |
| GFX-0.2 | GFX-0.2 | GFX-0.1 | #41 |
| GFX-0.3 | GFX-0.3 | GFX-0.1, GFX-0.2 | planned |
| GFX-0.4 | GFX-0.4 | GFX-0.3 | planned |
| GFX-0.5 | GFX-0.5 | GFX-0.4 | planned |
| GFX-0.6 | GFX-0.6 | GFX-0.5 | planned |
| GFX-A.1 | GFX-A.1 | GFX-0.1 | planned |
| GFX-A.2 | GFX-A.2 | GFX-A.1 | planned |
| GFX-A.3 | GFX-A.3 | GFX-A.1 | planned |
| GFX-0.7 | GFX-0.7 | GFX-0.3, GFX-0.4, GFX-0.5, GFX-A.1, GFX-A.2, GFX-A.3, GFX-0.6 | planned |
| GFX-0.8 | GFX-0.8 | GFX-0.6, GFX-0.7 | planned |

The inspected PR #43 source manifest also contains the persistent `continuousImprovement` policy. The adapter must preserve that field and its requirements for primary-source research, source/revision/content-hash provenance, measured baselines, versioned follow-on proposals, independent review and owner acceptance. The source schema remains the GFX-specific validator boundary.

The adapter must compare the imported source IDs and dependency arrays to this source manifest at runtime; this table is a review map, not a replacement source of truth.

## 3. Field mapping

| GFX source property | Ecosystem target representation | Preservation rule |
|---|---|---|
| `schemaVersion` | `workloadAdapters[].adapterId` plus source schema identity | Keep source schema version; require explicit adapter version |
| `campaignId`, `repository`, `defaultBranch` | Workload identity plus Compiler repository pin | No implicit repository or branch substitution |
| `activation.state`, `blockingGates` | Workload status and blocker evidence | Activation remains BLOCKED until all listed prerequisites qualify |
| `executionPolicy` | Inherited adapter policy plus stricter portfolio policy | Effective permissions are the intersection; no weakening |
| `generationRequirements` | Typed capability requirements | False/missing capabilities remain unavailable |
| `milestones[].id` | `sourceMilestoneIds` and imported workload milestones | Preserve exact IDs; reject duplicates |
| `dependsOn` | Imported workload DAG and cross-workload dependency edges | Preserve every edge; reject dangling/cyclic graph |
| `existingPullRequest`, branch and SHA | Typed `existingRecords` plus exact ref snapshot | Refresh live state; stale SHA blocks qualification |
| `agentRoles` | Workload specialist-role metadata | Role declarations do not imply a worker exists |
| `allowedPaths` | Workload-local path allowlist | Must remain equal or more restrictive |
| `deliverables` | Workload acceptance outputs | Do not drop outputs |
| `acceptanceGates` | Evidence/acceptance predicate list | Preserve every gate; add portfolio-wide gates only |
| `hardStops` | Adapter hard stops | Union with global hard stops; never override |
| `requiresRealWindowsRuntimeEvidence` | Evidence class: actual Windows runtime | Keep per milestone |
| `requiresPhysicalGpuEvidence` | Evidence class: physical GPU capture | Keep per milestone, especially GFX-0.6/0.7/0.8 |
| `requiredOwnerDecisions` | Decision-gate references | Unresolved decisions remain BLOCKED |

## 4. Adapter validation and round-trip proof

DGA-0.2 must demonstrate:
- Parse source GFX v1 with strict duplicate-key and UTF-8 handling.
- Validate the source document against the existing `GfxCampaign.v1.schema.json`.
- Import into the universal workload adapter without losing a single source milestone, dependency edge, PR pin, path, deliverable, acceptance gate, hard stop, owner decision or GPU evidence requirement.
- Emit a deterministic adapter projection and compare a semantic source/target crosswalk.
- Re-export the GFX source projection and prove semantic round-trip equality.
- Mutate seeded source fixtures (remove GPU gate, drop dependency, widen allowed path, alter PR head, erase hard stop) and prove the adapter rejects each mutation.
- Preserve GFX validator #43 as the specialized GFX readiness oracle; the universal validator must call the adapter contract and must not copy/reimplement GFX-only rules loosely.

## 5. Additional workloads

The universal workload collection also declares:
- Pixel Art: PA-0.1 to PA-0.6, its own coordinate/scaling, atlas, batching, skeletal, tilemap and real-runtime capture gates.
- Hybrid 2.5D: H25-0.1 to H25-0.6, its own depth/camera/render-graph, lighting, navigation and measured-runtime gates.
- Engine/IDE/Honour War integration: existing issue and PR references, including Engine #94 and #101/#102, IDE #4–#6 and Honour War #16/#17.

These declarations are roadmap contracts only. They do not qualify any renderer, importer, IDE, Engine or game capability.

## 6. Security inheritance

The adapter cannot grant new capabilities. Global policy is fail-closed:
- No arbitrary shell/command fields or model-facing process execution.
- No workspace writes, network calls, downloaded-executable launch, default-branch writes, auto-merge or release by DGA-0.2.
- No credentials in chat/model context; local mode must work without GitHub authorization.
- Exact-head evidence and explicit owner acceptance remain required.
- Unsupported schema versions and unknown fields reject.

