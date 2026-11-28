# DGA-GFX-0.5H - Win64 network ABI contract and IP-pinned HTTPS transport

Increment: DGA-GFX-0.5H candidate
Parent: DGA-GFX-0.5G PR #52, exact parent head 4fb3a7feec9dcbc5e04ebeab54e54ca987ce389a
Candidate branch: devagent-gfx-ip-pinned-https-20261129
Scope: H.1 contract and H.2 bootstrap transport reference
Model readiness: BLOCKED
Native Sharnou Winsock/Schannel executable: NOT IMPLEMENTED

## 1. Result classification

This candidate contains two distinct deliverables that must not be conflated:

- H.1 is a versioned manifest-backed design contract for a restricted Windows x64 Winsock, Schannel and Crypt32 API subset. The Stage0 compiler source was audited against the exact parent commit. The manifest is not consumed by the compiler.
- H.2 replaces the prior hostname-based HttpWebRequest path with a direct numeric-IP socket and a strict TLS/HTTP reference transport in the Windows PowerShell/.NET bootstrap. It is intended to remove the DNS-check/request re-resolution race in the currently executable crawler path.
- TLS uses .NET Framework SslStream with the original DNS hostname supplied as the TLS target, revocation checking enabled, and no custom certificate-validation callback. On Windows this is the platform TLS integration path; this is not a Sharnou-generated direct SSPI/Schannel implementation.
- No general typed FFI was added to Stage0. No native Sharnou executable was generated. Native compiler ABI acceptance and direct native Schannel remain BLOCKED.

## 2. H.1 - manifest-backed Win64 API/ABI contract

Machine-readable files:

- Projects/DevAgent/Abi/GfxNativeWin64NetworkAbi.v1.json
- Schemas/DevAgent/GfxNativeWin64NetworkAbi.v1.schema.json
- Tests/Test-GfxNativeWin64AbiContract.ps1

The v1 contract pins AMD64 PE32+, 8-byte pointers, little-endian memory, Microsoft x64 register/stack rules, a strict allow-list of Ws2_32.dll, Secur32.dll and Crypt32.dll symbols, argument count and type references, ownership and release rules, error domains, and the core socket, resolver, Schannel and certificate structures. It includes modern SCH_CREDENTIALS and TLS_PARAMETERS layouts, the SECPKG_CONTEXT_STREAM_SIZES result used with QueryContextAttributesW, and a separately marked legacy SCHANNEL_CRED layout. SCHANNEL_CRED is deprecated and is not the intended native implementation path.

The first four integer/pointer arguments use RCX, RDX, R8 and R9. The caller reserves 32 bytes of shadow space, maintains 16-byte call-site stack alignment and places later arguments at caller pre-call RSP + 0x20 + 8 * (argument index - 4). Nonvolatile GPRs and XMM6-XMM15 are preserved. The native implementation must also provide unwind metadata and large-frame stack probing.

### Exact Stage0 audit

Audited source: Stage0/SharnouCompiler.ps1, Git blob ee01ef77b068df5d149934fbf463c43b34c54bf3 at parent head 4fb3a7feec9dcbc5e04ebeab54e54ca987ce389a.

The reviewed source currently has:

- Integer and String AST types, not a general native pointer/structure/handle type system.
- A fixed builtin registry with hand-written argument and return descriptions.
- Hand-emitted machine-code sequences for builtin operations.
- A canonical fixed-range IAT emitter and hardcoded import DLL/symbol tables.
- No manifest reader, general typed-import grammar, declarative API signature registry, generic struct layout engine or signature-driven register/stack call-lowering path.
- No Winsock, Secur32 or Crypt32 import descriptors in the audited linker tables.
- No direct Schannel handshake implementation.

Therefore H.1 is a contract and static audit slice, not a compiler feature. Its tests verify manifest consistency and verify the documented Stage0 limitations. They do not emit or execute a native Winsock API call.

Issue #1 and PR #18 remain separate integration prerequisites. PR #18 is still an open draft/unmerged candidate; its ABI work must not be silently treated as accepted default-branch compiler capability. Even the separate ABI candidate does not by itself supply the complete manifest-driven import/type system required by this contract.

## 3. H.2 - DNS answer pinning and direct socket connection

The Windows bootstrap transport now follows this sequence:

1. Require HTTPS, port 443, a DNS hostname, no user-info and no query string.
2. Resolve the hostname once with the Windows/.NET system resolver and capture the complete returned A/AAAA set.
3. Canonicalize IPv4-mapped IPv6 records, reject the hostname if any answer is special-purpose or non-global, then deduplicate the approved set.
4. Select one vetted numeric address and create a TCP Socket for that address family.
5. Connect to an IPEndPoint built from the numeric IP and port 443. No HTTP URL stack, hostname socket overload, proxy, PAC, or second application-level DNS lookup is used.
6. Read the connected RemoteEndPoint and require exact address and port equality with the selected endpoint before TLS starts.
7. Keep the hostname only for TLS identity and the HTTP Host header.

The address policy is intentionally conservative and is based on the IANA IPv4 and IPv6 Special-Purpose Address registries (both last updated 2025-10-09 at review time). IPv4 blocks include unspecified, private, shared address space, loopback, link-local, documentation, protocol assignment, AS112, AMT, benchmarking, multicast and reserved/broadcast ranges. IPv6 must be in global-unicast 2000::/3 and outside the IANA special-purpose blocks, including IETF protocol assignments, documentation, 6to4, AS112, SRv6 SIDs, transition and NAT64 ranges. Some globally reachable special-purpose allocations are deliberately rejected because the policy rejects special-purpose addresses, not merely addresses marked non-globally-reachable. Any non-global or special-purpose result in a mixed A/AAAA answer set rejects the whole hostname rather than selecting a convenient public answer.

This closes the prior time-of-check/time-of-use gap between DNS preflight and the actual HTTP connection in the bootstrap crawler: the socket connects to the numeric address that was checked, and the actual peer endpoint is compared to that same address.

## 4. TLS identity, trust and protocol

The TLS client handshake uses the original Uri.DnsSafeHost as AuthenticateAsClient targetHost. That preserves the DNS identity for SNI and certificate hostname validation while the underlying TCP connection remains pinned to the chosen numeric endpoint.

The client explicitly selects TLS 1.2 and the overload with certificate revocation checking enabled. No ServerCertificateValidationCallback is installed; no permissive or accept-all certificate policy is present. Authentication fails closed if the stream is not authenticated, encrypted or negotiated at the required protocol version. The code does not downgrade to HTTP or another TLS version.

The exact native Schannel design remains specified by the H.1 manifest: AcquireCredentialsHandleW, InitializeSecurityContextW, QueryContextAttributesW, EncryptMessage, DecryptMessage, DeleteSecurityContext, FreeCredentialsHandle and Crypt32 chain-policy calls. New native code must use SCH_CREDENTIALS (Windows 10 version 1809 / Windows Server 1809 or later) rather than deprecated SCHANNEL_CRED. The present bootstrap does not call those exports directly from Sharnou-generated machine code. It uses the Windows .NET TLS facade. A future native port must implement the complete Schannel token handshake, incomplete-message loop, extra-buffer handling, stream-size queries, certificate chain/name/revocation policy, close-notify and all failure cleanup without relying on this managed implementation.

## 5. HTTP/1.1 framing and crawl integration

All robots.txt, sitemap and page requests continue to flow through the same Invoke-GfxOwnedHttpGet transport entry point. It sends one GET request with Host, Connection: close and Accept-Encoding: identity. It never follows redirects or consults an HTTP proxy.

The response parser is bounded and strict:

- HTTP/1.1 status line only; interim and protocol-switch responses rejected.
- 32 KiB maximum header block and at most 128 response headers.
- Duplicate headers and obsolete folded headers rejected.
- Content-Length must be a single canonical unsigned decimal value.
- Transfer-Encoding is accepted only as one chunked coding; Content-Length plus Transfer-Encoding is rejected.
- Chunk extensions and trailers are rejected; chunk count is capped at 4096 and total chunk framing overhead at 64 KiB.
- Close-delimited response bodies are accepted only within the configured body cap.
- Compressed entities are rejected; request compression is identity-only.
- Per-response body cap remains at most 2 MiB.
- Direct connect deadline is 8 seconds; socket read/write timeouts are 12 seconds; the framed HTTP read deadline is 20 seconds.

The existing robots policy still fails closed when the robots resource is denied or unavailable. Redirect status and Location are returned as metadata but are not followed.

## 6. Security and implementation boundaries

This reference transport is a substantial improvement to the current Windows bootstrap crawler, but it does not complete native H.2/H.3 acceptance:

- System DNS resolution in the .NET Framework bootstrap is synchronous and is not cancellable by the current API. The TCP connect, TLS stream and HTTP phases are bounded. A native resolver wrapper must add a true cancellable/deadline strategy or document an equivalent bounded resolver contract.
- The tests are offline. They cover address classification, mixed-answer rejection, endpoint comparison, response framing, TLS policy source invariants and inherited retrieval regressions. They do not perform a public Internet crawl or a live TLS handshake against a trusted fixture.
- The selected SslStream overload enables certificate revocation checking and its documentation requires checking IsEncrypted and IsSigned after authentication; OS-managed revocation retrieval behavior remains governed by the Windows trust platform.
- The bootstrap currently pins TLS 1.2 explicitly. Native Schannel work must separately choose and qualify protocol policy against the supported Windows SKU baseline; it must not re-enable deprecated protocols or silently accept a downgrade.
- There is no native generated Sharnou executable for the new imports, and no direct Schannel SSPI buffer/token integration test.
- The crawl command still requires explicit EnableNetwork. Do not enable a background crawler, remove operator seed controls, or promote arbitrary-domain unattended crawling solely on the basis of this bootstrap reference.

## 7. Acceptance still required

H.3 must add Windows integration tests with a controlled TLS fixture and a test-only resolver/connection seam. It must verify positive TLS/SNI/hostname identity, wrong-name and untrusted-chain failures, revocation behavior, actual peer endpoint mismatch rejection, IPv4/IPv6 selection, mixed-answer refusal, connect/read timeout and cancellation, malformed/truncated chunk and length framing, and socket/stream cleanup across injected failures.

The native compiler port remains gated on a reviewed typed import/type-layout/call builder, PE import-table verification, Issue #1 stack-probe and unwind acceptance, runtime argument/register/stack probes, and exact-head Windows execution. Until those gates pass, nativeWinsockAbi=BLOCKED and nativeSchannel=NOT_IMPLEMENTED.


## 8. Platform/API references used by the contract

The manifest is a pinned engineering contract and must be rechecked when the supported Windows SDK baseline changes. Current references used during this review:

- Microsoft Learn, GetAddrInfoW / ADDRINFOW: https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/nf-ws2tcpip-getaddrinfow and https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/ns-ws2tcpip-addrinfow
- Microsoft Learn, WSADATA: https://learn.microsoft.com/en-us/windows/win32/api/winsock/ns-winsock-wsadata
- Microsoft Learn, SCH_CREDENTIALS and TLS_PARAMETERS: https://learn.microsoft.com/en-us/windows/win32/api/schannel/ns-schannel-sch_credentials and https://learn.microsoft.com/en-us/windows/win32/api/schannel/ns-schannel-tls_parameters
- Microsoft Learn, deprecated SCHANNEL_CRED: https://learn.microsoft.com/en-us/windows/win32/api/schannel/ns-schannel-schannel_cred
- Microsoft Learn, SecPkgContext_StreamSizes: https://learn.microsoft.com/en-us/windows/win32/api/sspi/ns-sspi-secpkgcontext_streamsizes
- Microsoft Learn, CertVerifyCertificateChainPolicy: https://learn.microsoft.com/en-us/windows/win32/api/wincrypt/nf-wincrypt-certverifycertificatechainpolicy
- Microsoft Learn, SslStream.AuthenticateAsClient(targetHost, certificates, protocols, checkCertificateRevocation): https://learn.microsoft.com/en-us/dotnet/api/system.net.security.sslstream.authenticateasclient
- IANA IPv4 and IPv6 Special-Purpose Address Registries: https://www.iana.org/assignments/iana-ipv4-special-registry and https://www.iana.org/assignments/iana-ipv6-special-registry


## 8. Exact-head Windows CI evidence - 2026-11-29

Corrected candidate head `355bd8946310be641086375b0777a57ceb0487cb` passed Windows run [46199380306](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199380306) SUCCESS.

- H.1 Win64 ABI contract/static Stage0 feasibility: 19/19.
- H.2 IP policy, peer-endpoint comparison, bounded HTTP parser and TLS source invariants: 28/28.
- Inherited 0.5G/F/E/D/C/B/A, DGA-0.3 journal, and DGA-GFX-0.4 GitHub adapter: 198/198.
- Total: **245 passed, 0 failed**.
- The earlier run [46199243375](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199243375) exposed one test assertion mismatch for XMM nonvolatile register representation; the schema and manifest now enumerate XMM6-XMM15 explicitly, and the corrected exact-head run passed.
- This CI run does not qualify a native Sharnou import/FFI call, direct SSPI/Schannel handshake, live certificate/revocation fixture, cancellable DNS, or public crawl. Native ABI implementation and H.3 remain blocked.


## 9. H.3 - controlled Windows security and interoperability qualification candidate

H.3 separates deterministic offline tests from claims about a native implementation. The production path remains a Windows PowerShell/.NET bootstrap transport; this section does not claim direct Sharnou-generated Winsock, SSPI or Schannel calls.

### Code changes

The H.2 transport now delegates numeric connection and TLS establishment to two private module functions:

- `Connect-GfxOwnedPinnedSocket` accepts only an `IPAddress`, port and bounded connect deadline. It constructs an `IPEndPoint` directly, performs no hostname resolution, and verifies the connected `RemoteEndPoint` address and port before returning the socket.
- `Complete-GfxOwnedPinnedTlsSession` rechecks the connected peer, uses the original DNS target name in `SslStream.AuthenticateAsClient`, fixes the client protocol to TLS 1.2, enables revocation checking, supplies no permissive validation callback, and disposes the socket and streams on handshake failure.

The production `Invoke-GfxOwnedHttpGet` resolves and vets the full A/AAAA response once, selects one vetted numeric address, and passes that address to the numeric-only connector. It then supplies `Uri.DnsSafeHost` separately as the TLS target. No test resolver, proxy, hostname-based HTTP client or redirect-following API is added to the exported module surface. The two helper functions are private and are not exported.

### Controlled test coverage

`Tests/Test-GfxPinnedHttpsQualification.ps1` uses loopback-only TCP fixtures and short-lived certificates created in the CurrentUser My store, with cleanup; it never writes to CurrentUser Root or LocalMachine trust stores and does not contact public websites. The positive TLS 1.2 fixture uses a test-only exact leaf-thumbprint pin while still enforcing the requested DNS name; the expired-certificate case uses the same test-only pin path but explicitly rejects `NotTimeValid`. Wrong-host, untrusted-chain and TLS-1.0-only negative handshakes use the production callback-free TLS helper. This is deliberately not an OS-trusted-chain acceptance test. The suite also checks IPv4/IPv6 public and special-purpose classification, whole-answer rejection if any A/AAAA answer is private or reserved, simulated DNS answer change after numeric selection, actual peer verification and mismatch cleanup, HTTP redirects, strict response limits and read deadlines.

The test proves the SslStream target-host/certificate-identity path and that the transport connects to the selected numeric endpoint. It does not independently parse raw ClientHello bytes to assert the SNI extension on the wire. A deterministic signed CRL/revoked-leaf fixture is not included; the test verifies that production revocation checking remains enabled, but **does not claim a revoked-certificate negative integration result**.

### Evidence boundary and remaining blockers

The caller-side TCP connect wait and TCP/HTTP read phases are bounded. Windows/.NET DNS resolution still uses the synchronous resolver in this candidate and cannot be cancelled through the current API. The DNS-change case is a controlled numeric-pin simulation, not a race against a mutable external DNS service.

H.3 does not qualify direct native Sharnou typed imports, Winsock, SSPI or Schannel; a Sharnou-generated native HTTPS executable; raw-wire SNI capture; a deterministic revoked-certificate/CRL fixture; cancellable system DNS; or unrestricted/unattended public crawling. The native compiler import/ABI gate remains separate.

The deterministic H.3 suite is added to the same Windows workflow as H.1, H.2 and all inherited DGA-GFX 0.5G/0.5F/0.5E/0.5D/0.5C/0.5B/0.5A/0.3/0.4 regressions. Acceptance requires the exact final head to pass H.1, H.2, H.3 and all **198 inherited regression cases** in one Windows run. Until exact-head evidence is available, this is **H.3 IMPLEMENTED CANDIDATE / WINDOWS QUALIFICATION PENDING**, not security acceptance.


## 10. Exact-head H.3 Windows qualification evidence - 2026-11-29

Final code/documentation head `e08b4da5e9802f95a84c9430f8c5b636f3eef179` passed Windows push run [46202610131](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46202610131) with every workflow step successful.

- H.1 Win64 ABI contract/static Stage0 feasibility: 19/19.
- H.2 numeric IP, peer binding and strict HTTP framing: 28/28.
- H.3 controlled TLS, peer binding, deadlines and cleanup: 21/21.
- Inherited 0.5G: 20/20; 0.5F: 12/12; 0.5E: 11/11; 0.5D: 11/11; 0.5C: 9/9; 0.5B: 26/26; 0.5A: 30/30; DGA-GFX-0.3: 30/30; DGA-GFX-0.4: 49/49.
- Inherited regression subtotal: **198/198**.
- Combined exact-head workflow: **266 passed, 0 failed** (H.1 19 + H.2 28 + H.3 21 + inherited 198).

The H.3 fixture setup does not modify CurrentUser Root or LocalMachine trust. The successful TLS 1.2 loopback case uses an exact ephemeral leaf-thumbprint test pin and DNS-name validation; it is not OS-trusted-chain acceptance. The expired-certificate test explicitly rejects `NotTimeValid`; wrong-host, untrusted-chain and TLS-1.0-only negative cases exercise the production callback-free helper. This is Windows managed-bootstrap qualification, not native Sharnou Winsock/SSPI/Schannel execution, raw-wire SNI capture, revocation-CRL qualification, cancellable DNS, or public crawl. Model readiness remains BLOCKED and crawling remains explicit opt-in.

The workflow success qualifies the H.3 candidate within those stated limits. It does not authorize PR merge, default-branch changes, a native TLS capability claim, public unattended crawling, or inference activation.
