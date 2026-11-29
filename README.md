# Sharnou Compiler

The repository contains the PowerShell/.NET Stage 0 native x64 bootstrap compiler. It emits AMD64 PE32+ images directly and does not invoke an external compiler, assembler, or linker.

## AI development governance - read first

Before any AI-assisted source generation, bug investigation, compiler repair, test modification, or Engine change, read [AI_START_HERE.md](AI_START_HERE.md). It defines the mandatory source-of-truth preflight and session-update process.

- [Master development plan and milestone map](Docs/AI-DEVELOPMENT-PLAN.md)
- [Latest AI session state and next action](Docs/AI-SESSION-STATE.md)
- [Known issue and blocker register](Docs/AI-ISSUE-REGISTER.md)
- [Persistent AI status issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8)
- [Restore exact 83-case regression baseline - issue #9](https://github.com/Sharnou/Sharnou-Compiler/issues/9)
- [Milestone 7A Windows acceptance - issue #10](https://github.com/Sharnou/Sharnou-Compiler/issues/10)

The AI must read these files from the current branch before every new code-generation or repair session, then update the live state and issue tracker when the session finishes. This is a repository workflow rule; it is not a claim of unattended background monitoring.

## Long-term renderer direction

The accepted product target is a self-contained Sharnou compiler/runtime/IDE/engine stack capable of producing a complete high-performance 3D MMORPG, not merely opening a graphics window. The renderer roadmap covers procedural and imported 3D geometry, glTF/GLB scenes, KTX2 material textures, metallic-roughness PBR, normal/roughness/metallic/AO maps, directional/point/spot lighting, cascaded shadows, skeletal animation and blending, large environments and terrain, particles and atmospheric effects, HDR/post-processing, GPU instancing, and LOD.

The design choice is a purpose-built Sharnou language and toolchain, not a C++-compatible toolchain. Sharnou owns its compiler, linker, runtime, asset pipeline, shader integration, engine APIs, and IDE workflow. The initial rendering backend is Windows x64 with D3D11/DXGI. No MSVC, Clang, Visual Studio, external assembler, or external linker is part of the build chain. Each renderer capability requires native runtime tests and real visual/performance evidence before being marked complete.

See [Docs/Renderer-Roadmap-3D-MMORPG.md](Docs/Renderer-Roadmap-3D-MMORPG.md) for the complete architecture, subsystem details, implementation phases, acceptance gates, and definition of done.

## Milestone 7A - Control flow

Stage 7A adds native if / else, while, and signed integer comparisons.

Supported comparison operators:

- < less than
- > greater than
- <= less than or equal
- >= greater than or equal
- == equal
- != not equal

A condition is an integer expression. Zero is false; any non-zero value is true. Comparisons produce normalized integer values 0 or 1.

Example:

    let index = 0;
    let total = 0;
    while (index < 5) {
        if (index == 2) {
            total = total + 10;
        } else {
            total = total + index;
        }
        index = index + 1;
    }
    print(total);

Blocks use lexical scopes. Variables declared inside an if, else, or while body are not visible outside that body. Each declaration still receives a unique stack slot in the function's existing stack-frame allocation.

The current subset deliberately rejects chained comparisons, string comparisons, else-if shorthand, logical AND/OR operators, and return nested inside a control-flow block. Use nested if statements to express nested conditions.

## Native x64 lowering

The frontend emits comparison nodes. The backend evaluates the left operand, saves it to a temporary stack slot, evaluates the right operand, then emits:

- mov ecx,eax to preserve the right operand
- mov eax,[rbp-disp32] to restore the left operand
- cmp eax,ecx to set the arithmetic flags
- signed SETcc AL (SETL, SETG, SETLE, SETGE, SETE, or SETNE)
- movzx eax,al to normalize the result to 0 or 1

An if condition emits test eax,eax followed by a near JZ rel32 branch. An if/else also emits a near JMP rel32 around the else body. A while loop marks its condition label, emits the condition and JZ rel32 exit, emits the body, and branches back with JMP rel32. Label references use the existing code-fixup pass. The Windows x64 calling convention, 32-byte shadow store, frame pointer, and stack alignment are unchanged.

## Commands

Run from the repository root in 64-bit Windows PowerShell 5.1:

    .\Build.ps1
    .\Run.ps1
    .\Test.ps1
    .\Dev.ps1

Test.ps1 executes Tests\Test-Stage7A.ps1, which compiles and runs eight positive programs, checks twelve invalid programs for line/column diagnostics and absence of output executables, and inspects generated code for all six SETcc forms and the branch/loop instructions.

The PE verifier is Tools\SharnouPEVerify.ps1. It checks the AMD64 PE32+ headers, four-section layout, import descriptors, required system imports, relocation block, and dynamic .text section size.

## Baseline regression note

The Milestone 6 branch imported for this work did not contain the 83-case regression-suite sources or their fixture directories. The previously reported local Milestone 6 pass is retained as project history, but this branch must not claim those 83 cases were rerun until that suite is checked into the repository and executed. The Stage 7A workflow runs the new control-flow suite on a Windows runner.

## Toolchain boundary

The bootstrap is PowerShell/.NET and emits PE32+ output itself. No MSVC, Clang, Visual Studio, external assembler, external linker, compiler package, or download is used.

## Autonomous SharnouDevAgent roadmap

The requested autonomous development-agent architecture is documented in [Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md](Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md) and tracked in [issue #14](https://github.com/Sharnou/Sharnou-Compiler/issues/14). The existing native DevAgent prototype on draft PR #7 is a test orchestrator, not an AI source-generating agent. The roadmap requires a safe typed tool broker, local in-process model inference, durable knowledge/task memory, validated agent profiles, bounded repair transactions, static reverse engineering, and optional external-provider adapters. No autonomous source execution is enabled by this documentation change.

### Automatic Sharnou graphics milestone campaign

The requested GFX campaign is defined in [Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md](Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md), with the machine-readable plan at [Projects/DevAgent/GfxCampaign.v1.json](Projects/DevAgent/GfxCampaign.v1.json) and its contract at [Schemas/DevAgent/GfxCampaign.v1.schema.json](Schemas/DevAgent/GfxCampaign.v1.schema.json). The plan covers GFX-0.1 through GFX-0.8 and GFX-A.1 through GFX-A.3, including dependencies, path allowlists, acceptance gates and draft-PR-only policy.

This is a campaign contract, not an active code generator. SharnouDevAgent still needs a genuine local inference runtime, typed patch/rollback tools, durable restart recovery, an accepted process broker and a native GitHub/evidence adapter before it can autonomously generate and qualify these milestones. Its activation state therefore remains BLOCKED; direct default-branch writes, automatic merges and releases are prohibited.


## SharnouDevAgent graphics campaign

The automatic GFX campaign, deterministic dependency planner and post-GFX-0.8 improvement policy are documented in Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md. DGA-0.2 validates and plans readiness; it is not yet the autonomous source generator. Follow-on graphics compiler improvements remain expected after GFX-0.8 and must be versioned, benchmarked, reviewed and owner accepted.


## DevAgent durable graphics task journal

DGA-GFX-0.3 adds an append-only task journal, hash-bound checkpoint store and restart recovery foundation. See the graphics milestone automation design at Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md. The component persists and reconciles task state; it does not run autonomous workers or a background research agent.


DGA-GFX-0.3 has passed Windows PowerShell 5.1 qualification: 30 tests, 0 failures, plus CLI and source-encoding checks. It adds an append-only task journal, hash-bound checkpoint chain and restart recovery; it does not enable autonomous execution or background research.


DGA-GFX-0.4 adds a read-only GitHub REST adapter for source and Actions provenance. It resolves branch references to exact commits, verifies source-file Git blob hashes and captures workflow-run and artifact metadata. Credentials are current-user DPAPI-protected. Windows PowerShell 5.1 qualification passed on the feature code/test head: 44 adapter tests and 30 durable-journal regression tests passed. No autonomous execution is enabled.


### DGA-GFX-0.4 - qualified read-only GitHub evidence foundation

DGA-GFX-0.4 now has a Windows PowerShell 5.1-qualified read-only GitHub REST adapter with commit-pinned source reads, Git-blob SHA-1 verification, independent SHA-256, exact-head Actions binding, artifact metadata and bounded metadata-only persistence through the durable DGA task journal. The final exact source/test head passed 49 adapter tests and the existing 30 journal tests; empty, singleton and paged PR-list responses are covered. See Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md. Artifact ZIP bytes are not retrieved or rehashed, and autonomous execution/background research remain disabled.


### DGA-GFX-0.5A - local inference contract foundation

DGA-GFX-0.5 begins the genuine Sharnou-owned in-process local inference track. The current 0.5A candidate adds a strict model profile, a pinned reference configuration, and a fail-closed readiness validator. It does not yet implement model parsing, tokenization, tensor math, a transformer, or inference. Model weights and tokenizer assets remain unpinned; native inference and Windows qualification are not yet performed. See [DGA-GFX-0.5 local inference engineering contract](Docs/DGA-GFX-0.5-LOCAL-INFERENCE.md). The DevAgent campaign remains blocked until the complete runtime and later security/patch-tool prerequisites are accepted.


DGA-GFX-0.5A is tracked in [draft PR #46](https://github.com/Sharnou/Sharnou-Compiler/pull/46), stacked on the DGA-GFX-0.4 adapter branch. Its model-profile and fail-closed readiness contract is a preparatory slice only; native inference remains unimplemented and blocked pending model artifact, numeric ABI, tokenizer, tensor, transformer and Windows runtime gates.


DGA-GFX-0.5A contract qualification passed on its exact source/test head: 30 contract, 30 inherited journal and 49 inherited GitHub-adapter tests passed under Windows PowerShell 5.1 (109 total, 0 failed). This validates the profile and fail-closed readiness gate only; native model inference remains unimplemented.


### DGA-GFX-0.5B - bounded Safetensors inspection

DGA-GFX-0.5B adds a bounded PowerShell qualification reader for Safetensors v1 headers, BF16 tensor metadata and offsets, plus an artifact lock and local SHA-256 verifier. This is not yet the native Sharnou model reader. The pinned upstream weight pointer records SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c` and 269060552 bytes; local verification and real-file inspection remain pending. Tokenizer hashes and independent license-file verification remain blocked. See [DGA-GFX-0.5B Safetensors engineering record](Docs/DGA-GFX-0.5B-SAFETENSORS.md).


DGA-GFX-0.5B candidate code/test head passed Windows PowerShell 5.1 qualification: 26 Safetensors tests, 30 DGA-GFX-0.5A tests, 30 DGA-GFX-0.3 journal tests and 49 DGA-GFX-0.4 adapter tests (135 total, 0 failed). This qualifies only the PowerShell header-inspection/preflight tool; the actual model file was not downloaded or parsed, tokenizer hashes and license text remain unverified, and the native Sharnou reader/inference remain unimplemented.


### DGA-GFX-0.5G - Sharnou-owned web search and LLM context

DGA-GFX-0.5G adds Sharnou's own bounded HTTPS crawler, robots.txt and sitemap handling, local corpus index, lexical tokenizer, BM25 search ranking, and source-addressed context assembler. It does not require Brave Search, a commercial search provider, an external tokenizer runtime, or an external inference engine. Network crawling is an explicit opt-in; searching the local index is offline. See [DGA-GFX-0.5G engineering record](Docs/DGA-GFX-0.5G-OWNED-WEB-SEARCH.md) and [draft PR #52](https://github.com/Sharnou/Sharnou-Compiler/pull/52).

The qualified 0.5G candidate passed its exact-head Windows push and pull-request workflows with 198 tests passed and 0 failed on commit 4fb3a7feec9dcbc5e04ebeab54e54ca987ce389a. PR #52 is still open/draft/unmerged and stacked on the earlier GFX candidate branch chain. This does not mean the feature is on the default branch.

The DGA-GFX-0.5G parent used HttpWebRequest after a separate DNS preflight, so the checked address was not pinned to the actual socket. DGA-GFX-0.5H now has a draft implementation candidate which removes that bootstrap DNS-check/request race using a numeric-IP Socket, RemoteEndPoint equality, and TLS identity bound to the original DNS hostname. The candidate TLS transport uses Windows .NET SslStream with revocation checking; it is not a Sharnou-generated direct SSPI/Schannel implementation. Native typed imports remain blocked by the current Stage0 compiler ABI. See [DGA-GFX-0.5H engineering record](Docs/DGA-GFX-0.5H-ABI-AND-PINNED-TLS.md) and [draft PR #54](https://github.com/Sharnou/Sharnou-Compiler/pull/54). H.3 still requires a controlled live TLS fixture, certificate failure tests, timeout/cleanup qualification, and native compiler ABI acceptance. The native transformer/inference runtime remains unimplemented and model readiness remains BLOCKED.


### DGA-GFX-0.5H - Win64 network ABI contract, IP-pinned HTTPS and TLS bootstrap


### DGA-GFX-0.5H.3 - controlled TLS security/interoperability qualification

The H.3 candidate factors numeric TCP connection and TLS establishment into private helpers used by the production bootstrap. Its Windows PowerShell 5.1 loopback suite uses short-lived CurrentUser My certificates without writing to either trust root store. The positive TLS 1.2 fixture uses a test-only exact leaf-thumbprint pin with DNS-name validation; wrong-host, untrusted-chain and TLS-1.0-only negative cases exercise the production callback-free TLS helper. The expired-certificate fixture explicitly rejects the `NotTimeValid` chain status. This is not an OS-trusted-chain acceptance test.

Exact-head Windows run [46202610131](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46202610131) passed on commit `e08b4da5e9802f95a84c9430f8c5b636f3eef179`: H.1 19/19, H.2 28/28, H.3 21/21, and all 198 inherited regressions 198/198. The combined workflow passed **266/266** with every step successful. The inherited suites were 0.5G 20, 0.5F 12, 0.5E 11, 0.5D 11, 0.5C 9, 0.5B 26, 0.5A 30, DGA-GFX-0.3 30 and 0.4 49. H.3 is therefore Windows-qualified within its documented managed-bootstrap fixture boundary.

H.3 is not native Sharnou Winsock/SSPI/Schannel. Raw ClientHello SNI capture, a deterministic revoked-certificate CRL fixture and cancellable system DNS remain open limitations. The positive test fixture does not prove OS-trusted-chain acceptance, and the deterministic DNS-change test is not a live DNS-rebinding race. Native transport and model inference remain BLOCKED; public crawling remains explicit opt-in and unattended arbitrary-domain crawling is not authorized.

DGA-GFX-0.5H adds a versioned manifest-backed Windows x64 network/TLS ABI contract for a restricted Winsock, Schannel and Crypt32 API subset. It records pointer and handle widths, the Microsoft x64 call frame, typed import signatures, structure layouts, ownership and error domains, and explicit rejection rules. Its source audit confirms that the current Stage0 compiler has a fixed builtin/IAT model rather than a general typed FFI. The manifest is not consumed by Stage0 and does not qualify a native API call.

The H.2 bootstrap replaces the parent crawler's hostname-based HttpWebRequest with a single DNS resolution, full A/AAAA answer policy check, direct numeric-IP TCP socket, and exact remote-peer address/port comparison. It keeps the original DNS host for TLS target identity, enables certificate revocation checks, rejects proxies and redirects, and parses bounded HTTP/1.1 response framing. Robots, sitemap and page requests share that transport. The IP special-use deny-list is based on the IANA IPv4/IPv6 Special-Purpose registries.

This candidate intentionally uses the Windows .NET SslStream facade for TLS because Sharnou's current compiler does not yet implement typed native SSPI/Schannel calls. It is not a native Sharnou TLS implementation or runtime ABI proof. DNS resolution is synchronous and not cancellable in this bootstrap; CI transport tests are offline synthetic fixtures and do not constitute a live trusted TLS handshake or public crawl. See [DGA-GFX-0.5H engineering record](Docs/DGA-GFX-0.5H-ABI-AND-PINNED-TLS.md) and [draft PR #54](https://github.com/Sharnou/Sharnou-Compiler/pull/54). The corrected code head `355bd8946310be641086375b0777a57ceb0487cb` passed [run 46199380306](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199380306); the final PR/documentation head `6cea90d88b1e736a6dbdb35207433bd36d429d53` also passed exact-head [run 46199649760](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199649760): H.1 19/19, H.2 28/28, and the inherited regression chain 198/198 (245/245 total). This is offline Windows CI for the manifest/static audit and PowerShell/.NET bootstrap, not native Sharnou FFI/Schannel or live TLS acceptance. H.3 remains open; model readiness stays BLOCKED, no background crawler is activated, and arbitrary-domain unattended crawling is not approved.


### DGA-GFX-0.5H.4 — manifest-backed native Win64 typed imports (design candidate)

The next proposed milestone is tracked by [issue #56](https://github.com/Sharnou/Sharnou-Compiler/issues/56) and specified in [DGA-GFX-0.5H.4-NATIVE-TYPED-IMPORTS.md](Docs/DGA-GFX-0.5H.4-NATIVE-TYPED-IMPORTS.md). It will turn the H.1 network ABI manifest into a strict compiler-consumed import allow-list, signature-driven Win64 register/stack call lowering, PE32+ import emission, independent verification of the final PE import table, and a bounded local WSAStartup/WSACleanup probe.

**Status: DESIGN CANDIDATE / IMPLEMENTATION NOT STARTED.** H.4 must first reconcile the separate open PR #16/#17 ABI candidates with the H.3 compiler branch. The current H.3 Stage0 source does not contain that stack-probe/unwind and runtime ABI integration. Issue #1 remains open until complete signature-driven call marshalling and Windows OS unwind-walk qualification pass.

H.4 does not perform DNS, socket connections, TLS, HTTP or public crawling. Its first native Winsock probe must not send network traffic. Native Winsock transport, Schannel TLS, HTTP integration and controlled live interoperability are later proposed H.5-H.8 milestones, each blocked on H.4 acceptance. The H.3 baseline remains 266/266 on its exact Windows-tested head; this is not evidence that H.4 has been implemented or tested.

The H.4 documentation branch's inherited regression guard passed Windows run [46203631718](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46203631718) on docs head `f9c6297e1863ddaad882385ae32d69e380cb32d8`: H.1 19/19, H.2 28/28, H.3 21/21 and inherited 198/198 (266/266 total). This confirms the existing H.3 regression chain remains green; it is not H.4 native-import implementation evidence.


 
### DGA-GFX-0.5H.4.0 - ABI foundation reconciliation

The immediate H.4 priority is [issue #58](https://github.com/Sharnou/Sharnou-Compiler/issues/58). The H.4.0 source graph audit is in [Docs/DGA-GFX-0.5H.4.0-ABI-FOUNDATION-RECONCILIATION.md](Docs/DGA-GFX-0.5H.4.0-ABI-FOUNDATION-RECONCILIATION.md).

PR #17 is the preferred ABI source candidate because it contains PR #16's stack-probe/unwind work. It must be transplanted selectively onto the H.4 branch; wholesale merge of the divergent candidate branch is prohibited. The current PR #17 helper still relies on manual RCX/RDX/R8/R9 setup, and Windows OS unwind-walk testing is missing. Baseline provenance and exact M1-M6/R25-R4 comparison also remain open.

Status: H.4.0-A static source reconciliation is complete; code integration and ABI acceptance are not. No native networking, TLS, crawler, model inference, or model-facing process execution is active.


## H.4.0-E - Frozen regression baseline provenance

The H.4.0-E design and evidence ledger are in [the baseline provenance record](Docs/DGA-GFX-0.5H.4.0-E-BASELINE-PROVENANCE-AND-COMPARISON.md) and [tracking issue #68](https://github.com/Sharnou/Sharnou-Compiler/issues/68). The PowerShell 5.1 auditor is in `Tools/BaselineProvenance`; it independently validates ZIP central-directory and local-header structure, safe Windows paths, decompressed member CRC-32/SHA-256, the original SHA256 sidecar, and deterministic archive inventories.

Synthetic qualification command (from 64-bit Windows PowerShell 5.1 at the repository root):

    .\Tests\BaselineProvenance\Test-BaselineArchiveAudit.ps1

The archive inventory CLI requires the exact externally supplied ZIP and pinned digest/size; it never fabricates or reconstructs a historical archive:

    .\Tools\BaselineProvenance\Invoke-BaselineArchiveAudit.ps1 -ArchivePath <archive.zip> -ExpectedSha256 <64-hex-digest> -ExpectedSizeBytes <bytes> -OutputInventoryPath <inventory.json>

When the original M1-M6 SHA256SUMS sidecar is available, also pass `-SidecarPath <SHA256SUMS.txt> -ExpectedSidecarSha256 <64-hex-digest>`. Archive comparison is a separate CLI parameter set using `-LeftInventoryPath`, `-RightInventoryPath`, and `-OutputReportPath`.

The synthetic auditor tests do not prove historical archive provenance. The original M1-M6 archive/sidecar and the distinct R25-R4 archive must be independently materialized and hash-verified before H.4.0-E can be accepted. No archive-contained executable is run by the audit.


For the historical M1-M6 archive, the original `SHA256SUMS.txt` is embedded in the ZIP. The auditor can verify it without extracting or modifying the source package:

    .\Tools\BaselineProvenance\Invoke-BaselineArchiveAudit.ps1 -ArchivePath <M1-M6.zip> -ExpectedSha256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164 -ExpectedSizeBytes 95939 -ExpectedEntryCount 126 -SidecarEntryPath Sharnou-Compiler-Milestone6/SHA256SUMS.txt -PathRootPrefix Sharnou-Compiler-Milestone6/ -ExpectedSidecarSha256 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9 -OutputInventoryPath <M1-M6-inventory.json>

The R25-R4 ZIP is inventoried independently with its pinned hash and size and no M1-M6 sidecar requirement. Compare the resulting inventories only after both have been independently verified.


For a one-command Windows PowerShell 5.1 audit of both pinned archives, use the real-baseline wrapper. It writes both inventories and the comparison into a new output directory, verifies the M1-M6 embedded sidecar, and requires the pre-reviewed DIFFERENT classification and file counts:

    .\Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1 -M1M6ArchivePath <M1-M6.zip> -R25R4ArchivePath <R25-R4.zip> -OutputDirectory <new-output-directory>

The wrapper strips only the M1-M6 outer archive folder from normalized comparison paths. Raw original names remain in the inventory, and the original archive SHA-256 pins are required before comparison.
