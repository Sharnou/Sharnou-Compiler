# Sharnou Independent Engineering Standard (SIES) 1.0

**Status:** Proposed central engineering standard; repository-by-repository adoption remains pending.  
**Owner:** Sharnou project owner.  
**Initial reference repository:** Sharnou/Sharnou-Compiler.  
**Effective principle:** Every Sharnou product must be independently engineered, testable, diagnosable and releasable, with every inter-project dependency explicit and versioned.

## 1. Purpose

Sharnou is an interconnected ecosystem, not a set of isolated source folders. Independence therefore means each project owns and qualifies its engineering responsibilities and consumes other projects only through explicit, versioned contracts. It does not mean duplicating every shared capability or forbidding declared dependencies.

No project may rely on undocumented implementation details, unversioned file layouts, assumed tool availability, implicit environment state, or unverified output from another project.

## 2. Normative requirements

### SIES-1 — Source and ownership

Each project must have:
- a clearly identified repository and default branch;
- its own authoritative source tree and code ownership;
- project-specific architecture, plan, issue register and session/release state;
- traceable commits for each accepted change;
- no source copied from another project without an explicit provenance and license record.

### SIES-2 — Dependency declaration

Every dependency crossing a project boundary must declare:
- producer and consumer project;
- exact interface/schema/API version;
- compatibility range and change policy;
- required capabilities and optional capabilities;
- source or package identity and integrity hashes where applicable;
- runtime/build/development-only classification;
- licensing and provenance;
- failure behavior and supported fallback, if any.

Undocumented coupling is a release blocker. Shared libraries or protocols are permitted when intentionally versioned, independently tested, and validated at the consumer boundary.

### SIES-3 — Build and toolchain integrity

Each project documents its actual build path, supported host/target architecture, required system APIs, build inputs and generated artifacts. Build evidence must state the exact toolchain identity and whether a build was genuinely executed.

For the Sharnou compiler-owned build path, the prohibited toolchain list remains strict: **never use MSVC, Clang, Visual Studio, MSBuild, CMake, a downloaded or hidden toolchain, external compiler, external assembler, or external linker.** No package-manager installation or hidden dependency resolution may bypass this policy. Any additional repository-level restriction remains in force.

Reverse-engineering and disassembly tools are not build dependencies. They may be used only when already present in an approved environment and only after recording exact executable path, version, SHA-256, command line, input identity, output identity, coverage and limitations. No tool may be downloaded to avoid an unavailable Sharnou capability.

### SIES-4 — Independent validation

Every project owns:
- deterministic unit and integration tests for its responsibilities;
- positive, negative, malformed-input and boundary tests;
- regression baselines with provenance and immutable hashes;
- independent validation of data received from other projects;
- machine-readable results with actual exit codes and pass/fail/skip totals;
- explicit NOT RUN and BLOCKED classifications.

A producer's own “success” status is not sufficient proof that its output is correct. Critical outputs need a separate checker, independent oracle, or external specification-derived validation appropriate to the risk.

### SIES-5 — Data and artifact contracts

Project-facing data formats must be documented and versioned. Parsers must:
- validate version, length, ranges, bounds and required fields;
- reject unsupported versions and malformed structures fail-closed;
- preserve unknown fields only when the format explicitly permits them;
- avoid unsafe implicit conversions;
- identify the source artifact and schema version in reports.

Generated binaries, packages, assets and evidence must have SHA-256 manifests. Hashes are identity evidence, not proof of correctness.

### SIES-6 — Runtime and failure containment

A project must document:
- its runtime dependencies and deployment requirements;
- configuration and persistent-state formats;
- trust boundaries and permissions;
- startup, shutdown, cancellation and recovery behavior;
- failure isolation and observable diagnostics;
- resource and performance constraints.

A crash or invalid state in one subsystem must not silently corrupt another project's durable state or accepted baseline.

### SIES-7 — Security and governance

Each project has its own threat model, secret-handling rules, permission boundaries, and release gates. Model-generated or user-supplied data must not gain execution or write authority merely by being parsed. Changes to frozen baselines, protected workflows, security policy, release branches, or promotion state require the repository's explicit authorization gate.

Automated agents can prepare evidence and candidate changes. They cannot self-authorize policy exceptions, declare their own independent attestation, bypass an owner decision, or promote a candidate solely because its own tests pass.

### SIES-8 — Release independence

Each project must produce a project-specific release manifest recording:
- source commit and branch;
- build toolchain identity and build inputs;
- output artifact paths, sizes and SHA-256 values;
- tests and actual execution environment;
- known limitations and unverified capabilities;
- dependency versions and compatibility;
- owner/reviewer acceptance state.

One project's release does not qualify another project unless the other project's own integration and qualification gates pass.

## 3. Project responsibilities and independent acceptance

| Project | Owned engineering boundary | Required independent acceptance |
|---|---|---|
| Sharnou Compiler | Language frontend, semantic analysis, IR, AMD64 backend, PE linker, runtime/ABI contracts | Language and ABI suites; independent IR/PE validation; genuine native Windows build/run evidence; reproducible output manifest |
| Sharnou Engine | Runtime lifecycle, platform layer, rendering, resource management, input, audio, asset decoding and world simulation | Engine-owned subsystem tests; real device/runtime execution; asset validation; performance and resource measurements |
| Sharnou IDE | Editing, project model, diagnostics, build/run/debug orchestration and workspace persistence | Independent workspace/schema validation; process-boundary and error propagation tests; compiler/engine protocol compatibility |
| Sharnou Graphics Compiler | Shader source analysis, graphics IR, validation, lowering, reflection and shader diagnostics | Independent IR/shader validation; known-good shader vectors; GPU execution evidence where claimed; reference/provenance records |
| Sharnou DevAgent | Planning, repository inspection, task journal, evidence collection, bounded changes and review orchestration | Permission-boundary, injection, restart/recovery, rollback, provenance and same-head regression tests; agent cannot be its own sole verifier |
| Honour War | Game rules, content, gameplay state, networking, persistence, asset manifests and shipping configuration | Game-level simulation/integration tests; server/client compatibility; save migration; anti-cheat/security review; reproducible target builds |

Each repository must record its own SIES adoption. This central file does not imply that Engine, IDE, Graphics Compiler, DevAgent or Honour War repositories have already adopted or passed the standard.

## 4. Shared-contract design

A shared contract is acceptable only if:
1. its schema/API is versioned;
2. its semantics are documented independent of its implementation;
3. producer and consumer compatibility is tested;
4. consumers validate inputs instead of trusting the producer;
5. breaking changes receive a new contract version or explicit migration;
6. implementation ownership and support lifecycle are declared.

The compiler may be an explicit declared build dependency for Engine/IDE/game products where architecturally intended. Such an edge must be recorded with compiler version, language/runtime ABI, artifact identity and compatibility. This does not allow Engine code to depend on undocumented compiler internals or vice versa.

## 5. Decoder-track application

For H.4.0-E.3.6:
- iced-x86 v1.21.0 and Zydis v4.1.1 with Zycore v1.5.2 remain preserved independent references and reverse-engineering inputs.
- Sharnou Decoder A and Decoder B are separate Sharnou-owned implementations.
- Their shared boundary is limited to a versioned normalized-result contract, input corpus representation and qualification harness.
- Expected golden results are a separately derived and independently reviewed source of truth.
- The frozen AMD64 vector corpus must be accepted before either Sharnou decoder is implemented.
- Neither third-party reference is silently deleted, replaced, upgraded or made a hidden Sharnou build/runtime dependency.
- No prohibited compiler, assembler, linker or downloaded toolchain is permitted to build Sharnou or the reference projects.

## 6. Evidence classifications

All project plans and reports use the following classifications consistently:
- **USER-REPORTED PASS:** exact user-reported local result; not independently executed by the assistant.
- **STATIC REVIEWED:** source or artifact inspected without runtime execution.
- **WINDOWS CI PASS:** named Windows run, exact tested commit, job and totals recorded.
- **NOT RUN:** no execution evidence.
- **BLOCKED:** a missing prerequisite or failed gate prevents acceptance.
- **ACCEPTED:** owner/reviewer acceptance after every required technical exit criterion is met.

A source change, a successful packaging operation, a matching decoder output, or an unsigned commit is not by itself a release qualification.

## 7. Adoption sequence

1. Publish this standard as a proposed central reference.
2. Audit Compiler, Engine, IDE, Graphics Compiler, DevAgent and Honour War against the requirements.
3. Create a small SIES adoption record in each repository with deviations, gaps, owners and acceptance tests.
4. Correct undocumented dependency edges before architecture expansion.
5. Qualify each project independently; then qualify documented cross-project integrations.
6. Record actual Windows/console target results where applicable. A plan or source scaffold does not satisfy runtime acceptance.

## 8. Definition of done

SIES adoption is complete for a project only when:
- ownership, source lineage and build path are documented;
- all dependency edges are versioned and integrity-bound;
- interfaces and data formats have validation tests;
- the project's own positive/negative/boundary regression baseline is reproducible;
- security/failure boundaries are tested;
- actual runtime claims have matching execution evidence;
- release artifacts carry provenance and SHA-256;
- known limitations and policy deviations are explicitly accepted by the project owner.

**Current status:** Standard documented in the Sharnou Compiler review branch. Cross-repository adoption and qualification remain pending; no other Sharnou repository is modified by this PR.
