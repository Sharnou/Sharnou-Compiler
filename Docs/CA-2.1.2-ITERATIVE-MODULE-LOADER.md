# CA-2.1.2 - Iterative Module-Graph Loading and Deterministic CLI Failure Semantics

**Status:** CA-2.1.2.1 exact-head Windows qualification passed; PR remains draft and unmerged.  
**Parent:** CA-2.1.1 branch head `54efbaa985ada82680b4e093e80f12eebf727a78`.  
**Candidate branch:** `devagent-ca212-iterative-module-loader-20261201`.

## 1. Authorization and invariant

This milestone replaces recursive module-loader descent with an explicit depth-first traversal stack. Module graph depth must no longer consume PowerShell function-call depth. It does not move the PowerShell recursion threshold, translate that threshold into a compiler limit, or add an arbitrary module-depth ceiling.

The existing frontend guards remain unchanged: expression nesting 24, unary operators 64, statement-block nesting 64, and semantic AST depth 64. The frozen 83/83 compiler reference is not edited, regenerated, or promoted.

## 2. Loader algorithm

`Load-Module` now owns an explicit list of suspended DFS frames. Each frame retains the module object and the next import-token index to process. The traversal:

1. Canonicalizes each module path with `Path.GetFullPath`.
2. Creates the module and marks it `Loading` before traversing dependencies.
3. Tokenizes the module once and stores its token array.
4. Processes import declarations in source order.
5. Advances the parent frame before pushing a newly discovered child.
6. Rejects an edge to a `Loading` module as a cycle.
7. Reuses an already `Loaded` module for duplicate imports and path aliases.
8. Sets `BodyStartIndex` to the first non-import token and marks the module `Loaded` when its imports are exhausted.
9. Returns the original root module after the explicit frame stack is empty.

The intended observable contract is unchanged: relative import resolution, case-insensitive canonical module identity, module registration order, import-list ordering including duplicate declarations, root marking, cycle detection, and body start positions. This must be demonstrated by Windows qualification, not inferred from code inspection alone.

## 3. Deterministic process failure - CA-2.1.2.1

An explicit outer `try/catch` owns the process boundary. Compiler work runs inside a child script scope; terminating errors escape to the outer catch, which emits one normalized `Sharnou compiler error:` line, removes partial output when safe, flushes stderr, and returns process status 1 for standalone `-File` invocation. When called in-process with PowerShell's call operator, the compiler rethrows a catchable terminating error instead of terminating the caller's host. Source/output canonical-path collisions are rejected before compilation and the source path is excluded from cleanup. This covers failures occurring before and during linking as well as the existing post-write verifier failure path. Success remains status 0 and requires the normal output generation and verifier path.

The process contract is explicit. Path normalization and collision detection are inside the same outer error boundary, so path-preflight failures also receive the stable process-level diagnostic. The old script-level trap is removed; it is not used as the process exit mechanism.

The process contract is:
- successful compile: exit code 0 and a PE output independently accepted by `Tools/SharnouPEVerify.ps1`;
- failed compile: nonzero exit code, deterministic stderr prefix, and no output executable.

## 4. Qualification added - seven cases, deterministic diagnostics and source preservation

`Tests/Frontend/Test-ModuleLoaderIterative.ps1` runs each compiler and verifier invocation in a separate Windows PowerShell process using `System.Diagnostics.ProcessStartInfo`, asynchronous stdout/stderr draining, and the actual process handle exit code. An independent child that calls `Environment.Exit(37)` verifies the harness reports 37 rather than fabricating a status. The compiler also records both `-File` and call-operator invocation context to verify CLI and in-process error behavior. It creates linear chains of 64, 1,024, and 4,096 imported modules, a diamond graph with repeated imports and a relative path alias, a missing-import failure, and a cyclic graph. Each failure case is repeated to compare stderr byte-for-byte and rejects PowerShell stack/record formatting. The source/output collision case records and compares the source SHA-256 before and after both attempts; the source file is not misclassified as a generated output. Successful outputs are independently verified. Failure cases require nonzero exit, the deterministic diagnostic prefix, and no executable.

The Windows workflow ran this suite on exact head `1b83017bddc2da801fa0479d195914ed63c6577a` (run `46645110941`). The retained CA-2.1.2.1 report records 8/8 checks passed. Missing imports, cycles and source/output collisions each returned exit 1 on repeated runs; diagnostics were byte-for-byte deterministic and clean. The source/output collision SHA-256 remained `3103A63A40EF641B3CF71E08325567A36F3FF5221B52912F22A2B2BF340C6D6F`. An injected post-write verifier rejection independently confirmed that a real 7,168-byte PE was observed and hashed, then removed; repeated runs produced the same emitted PE hash and deterministic diagnostic. All four successful graph cases independently passed PE verification. The retained frontend artifact records 13/13 passed with limits 24/64/64/64. The full workflow also completed successfully, including the H.4.0-C signature-marshalling regression and the separate historical M1-M6 replay.

## 5. Explicit non-goals and verified baseline scope

No module-count, module-depth, path-depth, source-byte, token-count, or memory ceiling is introduced in this change. Resource budgets, if required, must be separately specified from measured resource behavior and must not masquerade as call-stack protection.

Retained CA-2.1.2.1 artifact: ID `15486888511`, SHA-256 `93c0e18d744b0d7967dc36d1828002f3e1a078e085af048176466f180405fe2e`. Retained frontend artifact: ID `15486388489`, SHA-256 `968b47254567080874d3849f1957527d00d9723ca4df7787db3272b89f5e315d`. The base-to-head changed-file comparison contains only the workflow, this documentation, `Stage0/SharnouCompiler.ps1`, and `Tests/Frontend/Test-ModuleLoaderIterative.ps1`; no frozen 83/83 reference path is changed. The frontend artifact independently records `frozen_e3_2_reference_modified=false` and identifies the unchanged historical reference run/artifact `46333190686` / `15338912261`.

No merge, baseline promotion, or release is authorized by this candidate.
