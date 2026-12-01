# CA-2.1.1 - Module Loader Recursion Boundary and Frontend Depth Requalification

**Status:** Evidence-only investigation; no production compiler change is authorized by this milestone.  
**Parent exact head:** <code>30f09e11e6c9559af52bff9c44be8d26ee8d15d7</code> (CA-4.9.4.1 evidence-report correction candidate).  
**Candidate branch:** <code>devagent-ca211-module-loader-boundary-20261201</code>.

## 1. Decision boundary

CA-2.1.1 determines the behavior of the recursive module loader before any production limit or implementation change is proposed.

At the parent head, <code>Stage0/SharnouCompiler.ps1</code> implements <code>Load-Module</code> recursively. It inserts a module into <code>$script:ModuleMap</code> in the <code>Loading</code> state, rejects a revisit while that module is still loading, and recursively calls <code>Load-Module -Path $target</code> for each import. This is effective cycle detection, but the inspected function does not impose an explicit maximum acyclic import depth.

The prior 768-module acyclic case compiled and passed PE verification. That result establishes behavior at the tested point only; it does not establish a maximum safe depth.

## 2. Preserved evidence and separation

The earlier CA-2.1 Windows observation is retained unchanged:

- Workflow run: <code>46619137948</code>.
- Exact tested head: <code>30f09e11e6c9559af52bff9c44be8d26ee8d15d7</code>.
- CA-2.1 observation artifact: <code>15470673963</code>.
- Acyclic chain: 769 modules, compiled in 4,976 ms, output size 7,168 bytes, independent PE verification passed.
- Four other frontend stress categories at depth 768 produced controlled diagnostics on the tested head.

The CA-2.1.1 run does not replace, rewrite, or reinterpret that artifact. It adds a separate module-depth matrix and repeats the existing frontend-depth regression suite.

The frozen 83/83 compiler reference, historical M1-M6 evidence, CA-4.9.4 verifier policy, and CA-4.9.4.1 evidence-report correction are outside the mutation scope. The compiler and PE verifier hashes are recorded before and after the measurement.

## 3. Acyclic module-chain matrix

The Windows harness generates independent linear import graphs at:

| Module count | Purpose |
| ---: | --- |
| 64 | Shallow loader control |
| 256 | Early scaling point |
| 768 | Reproduction of the prior successful scale |
| 1,024 | First point above the prior 768-module observation |
| 2,048 | High-depth stress point |
| 4,096 | Maximum requested stress depth |

Each graph consists of one root source plus the stated number of imported modules. Each imported module has at most one outgoing import, so the import recursion depth is directly observable and is not conflated with fan-out.

Every compile is executed in its own Windows PowerShell child process. Standard output, standard error, process ID, exit code, elapsed time, timeout state, termination confirmation, peak working set (when available), input hash, output hash, and diagnostic classification are retained. A timeout or an unhandled failure is not relabeled as a stack overflow without a corresponding signature.

Every successful compiler output is independently passed through <code>Tools/SharnouPEVerify.ps1</code> in a separate child process. Every failed compiler case is checked for the absence of an executable output. The harness deletes a stale output before each invocation.

The matrix is observational. It does not choose an arbitrary production limit. If all points succeed, the supported statement is only that the tested range completed. If a failure is observed, the result brackets the next investigation; it does not automatically prove the exact maximum safe depth.

### Adaptive boundary refinement

When the coarse matrix contains at least one independently verified success and a greater depth classified specifically as PowerShell `CallDepthOverflow`, the harness performs an adaptive binary search between the greatest successful coarse point and the smallest greater CallDepthOverflow point.

Each midpoint is a newly generated acyclic chain and runs in a fresh Windows PowerShell child process. A midpoint advances the lower bound only when compilation succeeds and independent PE verification passes. It advances the upper bound only when the same PowerShell CallDepthOverflow signature is observed, no output executable exists, and child termination is confirmed. A timeout, abnormal exit, controlled diagnostic, PE-verifier failure, or other unexpected result stops refinement and is retained as a distinct outcome rather than being treated as a stack boundary.

A PowerShell `CallDepthOverflow` that terminates its child process and leaves no output is the measured upper boundary, not a native process crash. Once the adjacent lower-success/upper-CallDepthOverflow pair is established, that observation is a successful completion of the boundary-measurement objective. The compiler invocation at the upper point remains a failed compilation, but the audit itself need not be red merely because the environment's recursion ceiling has been measured. Fatal native/CLR stack failure, timeout, abnormal exit, unverified output, or an unrefined boundary remains a failed audit.

The refinement is capped at 12 midpoint probes. The harness reports the lower verified imported-module count, the upper CallDepthOverflow imported-module count, whether they are adjacent, the number of probes, and the reason refinement stopped. This establishes an observed transition for this specific Windows PowerShell/runtime environment and generated linear graph; it is not automatically a portable or production-safe limit.

### Preliminary result requiring requalification

A preliminary coarse run at head `da80114717bb6f67fb328de03e38fb6d6123026d` (run 801, artifact `15474473994`) showed that 64, 256, and 768 imported modules compiled and passed PE verification, while 1,024, 2,048, and 4,096 produced the PowerShell `CallDepthOverflow` diagnostic. The same archive showed the cycle controls reaching the expected cycle-rejection diagnostic.

That preliminary run is not an accepted CA-2.1.1 evidence package: the observations were generated, but a harness-scope error prevented the final JSON report and canonical input inventory from being written. The evidence is therefore retained as a development diagnostic only. The corrected harness reruns the complete matrix, writes the report and inventory, and refines the 768-to-1,024 interval. No final boundary is claimed from the preliminary run.

## 4. Independent cycle tests

The harness tests a two-module cycle and a 64-module ring cycle independently from the acyclic matrix. Both must be rejected by the existing <code>Loading</code>-state cycle detection, and neither may leave an executable.

Cycle rejection and acyclic depth are distinct properties. Passing the cycle tests does not demonstrate a safe maximum for a long acyclic chain.

## 5. Frontend depth requalification

The Windows workflow also reruns the existing <code>Tests/Frontend/Test-FrontendDepthGuards.ps1</code> suite with its 768-module acyclic control. This requalifies the current unary, expression, block, semantic-AST, shallow-control, module-chain, and cycle expectations without changing their accepted limits.

The existing depth contract remains:

- Expression nesting: 24.
- Unary operators: 64.
- Block nesting: 64.
- Semantic AST depth: 64.

No changes to these limits are part of CA-2.1.1.

## 6. Outcome interpretation

The harness distinguishes at least:

- <code>COMPILED_AND_VERIFIED</code>: compile succeeded and independent PE verification passed.
- <code>CONTROLLED_DIAGNOSTIC</code>: a source-located diagnostic was produced and no executable was left.
- <code>CALL_DEPTH_OVERFLOW</code>: PowerShell reported its call-depth overflow signature.
- <code>FATAL_STACK_FAILURE</code>: a stack-overflow or fatal execution signature was captured.
- <code>TIMED_OUT</code>: the child exceeded its explicit deadline.
- <code>ABNORMAL_EXIT</code>: the child exited nonzero without a more specific classification.
- <code>EXIT_ZERO_WITHOUT_EXECUTABLE</code>: the child exited zero but produced no executable and no recognized source-located diagnostic.
- <code>PE_VERIFICATION_FAILED</code>: compiler output existed but the independent verifier did not pass.
- <code>EXPECTED_CYCLE_REJECTION</code>: a cycle was rejected and no executable was produced.

A failed high-depth child does not terminate the parent harness. The report and raw child logs are written before the harness returns a failing status for uncontrolled behavior. The workflow uploads evidence with an unconditional artifact step.

## 7. Acceptance criteria

CA-2.1.1 is evidence-complete only when:

1. The 64-module control compiles and passes independent PE verification.
2. Every requested depth is represented in the report, including timeouts and abnormal outcomes.
3. Compiler and verifier source hashes are unchanged before and after the run.
4. The module-input inventory is complete and its canonical SHA-256 is recorded.
5. The two-node and 64-node cycles are rejected without output.
6. No failed compiler invocation leaves a PE or executable file.
7. The existing CA-2.2 frontend depth guard suite passes unchanged.
8. The frozen 83/83 reference and historical artifacts remain untouched.

A PowerShell CallDepthOverflow can be an accepted boundary observation only when its child terminated, no executable was left, and adaptive refinement reduced the lower-success/upper-overflow interval to adjacent imported-module counts. Fatal native/CLR stack failures, timeouts, abnormal exits, verifier failures, incomplete matrix coverage, invalid cycle controls, or an unrefined CallDepthOverflow bracket leave the acceptance gate red. A red run must be inspected; it must not trigger a production change by itself.

## 8. Observed Windows qualification results

Three independent Windows Actions runs measured a narrow but non-identical PowerShell recursion transition. All three used Windows build `10.0.26100.0`, Windows PowerShell Desktop `5.1.26100.33822`, x64. The Stage0 compiler hash remained `029976fe8be1022855de2f2fed0cdb9fd1bbae84584fa4e8825017aa0512a906`; the PE verifier hash remained `03ab6e8cf1246cdf5df0f9670c214a29bda3832dcdc1cb1a02328c5b17d456ee`.

| Actions run | Exact tested head | Highest verified imported-module count | First adjacent CallDepthOverflow count | Evidence result |
| ---: | --- | ---: | ---: | --- |
| 804 | `608e89bbddb4726c93f912455032a2135a61d7fb` | 817 | 818 | Complete report and inventory; first version of the harness still counted the expected CallDepthOverflow as an uncontrolled outcome, so one audit assertion failed. |
| 806 | `ba09f616ea322dbf7ab558c5464c91c4f04b6337` | 821 | 822 | 10/10 harness assertions passed; frontend-depth requalification passed 13/13. |
| 807 | `6fdf7c55a86db1af23ea9c88455e421e20804ba1` | 819 | 820 | 10/10 harness assertions passed; frontend-depth requalification passed 13/13. |

Artifacts retained: run 804 artifact `15476366034` (SHA-256 `ff75e9c600b27ae2552c489a3755c171d0cc64ab34fc00b68916c6ea280b82e8`); run 806 artifact `15477076803` (SHA-256 `bf858f8a5a085552b3ef0a7cd35e06ee66c93c4d3c21923355f5ff70f3526822`); run 807 artifact `15479170393` (SHA-256 `9dda381a6db63e3f66c66ad3a661429bf954d73d69cf00bb68501ef6fe1f034a`). Independent archive inspection of the accepted run 806 and run 807 packages found every generated input file, matched all recorded byte counts and SHA-256 values, and reproduced each canonical inventory digest.

The threshold moved across runs: 817/818, 821/822, then 819/820. Therefore the bisection identifies an adjacent transition for each individual child-process run, but the transition is not a fixed imported-module count across separate Windows Actions executions. The stable conclusion is that this PowerShell 5.1 environment begins to exhaust its script call-depth allowance at approximately 818-822 imported modules in the tested linear graph; do not turn any one observed count into a production limit.

Across these recorded measurements:

- No native/CLR stack-overflow signature was observed (`fatal_stack_failure_count=0`).
- Each PowerShell CallDepthOverflow child terminated, timed out false, and left no executable output.
- The 2-node and 64-node cycles were rejected without executable output.
- The existing frontend-depth regression remained 13/13.
- A noteworthy command-line contract defect was observed: PowerShell child processes emitted CallDepthOverflow or cycle-rejection errors to standard error but reported process exit code 0. Therefore an exit code alone is not a reliable compiler-success signal for these failure paths; output existence and independent PE verification were required to classify success.

These measurements establish an environment-specific recursion ceiling and its run-to-run variability. They do not establish a stable portable safe depth. The production path should not rely on the PowerShell recursion ceiling.

## 9. Next decision after the evidence

The harness now performs isolated midpoint probes automatically when a verified depth and a higher PowerShell CallDepthOverflow outcome establish a valid bracket. The resulting report must distinguish:

- an explicit compiler diagnostic,
- PowerShell <code>CallDepthOverflow</code>,
- native CLR or process stack failure,
- timeout or resource exhaustion,
- successful compilation with invalid PE output,
- and incorrect command-line exit semantics.

### Recommended code-bearing follow-up

The evidence supports **CA-2.1.2 - Iterative Module-Graph Loading and Deterministic CLI Failure Semantics** as the next production milestone. Prefer replacing recursive `Load-Module` descent with an explicit DFS frame stack rather than encoding a PowerShell-version-dependent recursion threshold as the compiler's permanent module limit.

The implementation must preserve the current observable loader contract:

1. Canonical full-path identity and relative-import resolution.
2. `ModuleMap` state transitions (`Loading` and `Loaded`) and cycle detection.
3. Import discovery order, duplicate-import behavior, root-module marking, and each module's `BodyStartIndex`.
4. Parent-frame resumption after a dependency is fully loaded.
5. No executable output after any import, parse, or graph-validation failure.
6. A nonzero process exit status for compiler failure; the current PowerShell error paths demonstrably emitted standard-error diagnostics while returning exit code zero.

The iterative traversal must still enforce independently specified resource budgets. Maximum module count, total source bytes, token count, path depth, and memory consumption are not interchangeable with call-stack depth and must be measured and specified separately. Qualification should include the existing 64-4,096 linear chains, deeper bounded cases, fan-out, diamond DAGs, duplicate imports, path aliases, cycles, and failure-output/exit-code assertions. Preserve the frozen 83/83 baseline.

No production source repair, new depth limit, baseline promotion, merge, or release is authorized by CA-2.1.1.
