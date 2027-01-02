# stage0-selfhost-gate

Purpose: prove compiler self-hosting from an actual deterministic source closure and emitted binaries.

Required sequence: resolve the full dependency-first closure; Stage0 -> Stage1Compiler.exe; Stage1 -> Stage2; Stage2 -> Stage3; PE-verify all compiler images; independently compare Stage2/Stage3 hashes and bytes; resolve the eleven-module closure twice and compare its SHA-256.

Exact invariant: SHA256(Stage2Compiler.exe) == SHA256(Stage3Compiler.exe), with byte-array equality. Manifest and on-disk hashes must agree. Ten-module historical evidence is insufficient.

Fail closed for any compiler failure, missing output, non-zero stderr, stale manifest, closure nondeterminism, missing module, or non-identical binaries. Earlier-head green CI cannot qualify the current SHA.

Evidence: Stage8C2 manifest, source bundle metadata, three PE files, compile logs and independently recomputed hashes. This gate is not an owner acceptance decision.
