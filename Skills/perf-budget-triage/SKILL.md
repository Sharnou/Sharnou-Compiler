# perf-budget-triage

Purpose: detect compile-latency, code-size, hot-loop and readability regressions without weakening determinism.

Baseline/candidate: Stage2Compiler.exe is the same-run baseline; Stage3Compiler.exe is candidate. Require the fixed point before benchmarking. Compile the same pinned hot-loop source three times with each; inspect and run both resulting executables five times.

Metrics: median compile wall time; output PE byte length and SHA-256; median runtime; exact stdout and exit status; UTF-8/no-BOM readability, no tabs/trailing whitespace, max 120 characters per line.

Budgets: candidate PE bytes must equal baseline and size must not increase. Candidate compile/runtime medians must be <= max(2.5 * baseline, baseline + 25 ms). Output must be deterministic and exact. These same-run values are a triage baseline, not a claim against an unrelated machine.

Preserve individual samples, medians, budgets, executable hashes/lengths, output and source hash in Build/CompilerSkills/perf-baseline-vs-candidate.json. Any nondeterminism, non-zero exit, budget overrun or readability failure blocks the gate.
