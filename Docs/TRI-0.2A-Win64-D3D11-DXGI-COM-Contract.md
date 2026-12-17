# TRI-0.2A — Win64 D3D11/DXGI COM contract freeze

**Parent:** A4-D / TRI-0.2 (#225)  
**Child:** TRI-0.2A (#265)  
**Required base:** 60adc8002b1dc94c49a43cf8c1abe9ba9dd3626f  
**Branch:** a4-d/tri-0-2a-com-contract-20261217  
**Disposition:** implementation candidate / contract-only / not qualified until exact-head Windows execution and independent artifact replay.

## Scope

Freeze a narrow compiler-owned contract for a Sharnou-native Win64 D3D11 renderer. This milestone introduces only versioned metadata, a strict schema, a PowerShell validator, adversarial tests and a Windows workflow. It does not change Stage0 code generation, PE emission, imports, native runtime or Engine behavior.

The compiler-owned identities are NativeStructRef<T>, ComRef<T>, RegisteredIID<T>, and ComOut<T>. RegisteredIID<T> is a pointer-only reference to a GUID selected from the exact closed set of 16 registered COM interfaces; QueryInterface pairs RegisteredIID<T> with ComOut<T>, while GetBuffer is specialized to RegisteredIID<ID3D11Texture2D> and ComOut<ID3D11Texture2D>. NativeStructRef<T> is a typed pointer to a registered native structure and never a by-value structure. ComRef<T> is a typed COM interface reference with explicit borrowed/owned state. ComOut<T> is a compiler-owned, initialized, eight-byte output cell bound to one registered interface IID. It is the only permitted way to model the selected COM output parameters that the native method writes.

These identities remain distinct from HANDLE, NativePointer<U8/I32>, NativeBuffer<U8/I32>, scalar integers and code pointers. The A4-C NativeBuffer ABI is unchanged.

## Pinned ABI rules

The target is AMD64 PE32+ with 64-bit pointers and Microsoft x64 unified calling convention. COM's implicit this pointer occupies RCX (ABI argument index 0). Explicit integer/pointer-class argument indices 1–3 use RDX, R8 and R9. Argument index 4 onward is stack-passed at caller RSP+0x20, RSP+0x28, etc.; the corresponding callee-entry offsets are +0x28, +0x30, etc. The caller supplies 32-byte shadow space and maintains 16-byte call-site stack alignment.

Each vtable pointer entry is eight bytes. Its byte offset is slot multiplied by eight. HRESULT remains signed 32-bit; ULONG and UINT remain unsigned 32-bit; void has no return value. A successful HRESULT must not be normalized to BOOL or coerced to an unsigned status.

## Interface inheritance and slot-base audit

The manifest records inherited slot count, first own slot, direct method ordinal, own method count and total slot count for every registered interface. The essential inheritance chains are:

- IUnknown: slots 0–2.
- IDXGIObject : IUnknown: inherited 3, own slots 3–6.
- IDXGIDeviceSubObject : IDXGIObject: inherited 7, own slot 7.
- IDXGISwapChain : IDXGIDeviceSubObject: inherited 8, own slots 8–17.
- ID3D11Device : IUnknown: own slots 3–42.
- ID3D11DeviceChild : IUnknown: own slots 3–6.
- ID3D11View : ID3D11DeviceChild: own slot 7.
- ID3D11Resource : ID3D11DeviceChild: own slots 7–9.
- ID3D11Buffer and ID3D11Texture2D : ID3D11Resource: own slot 10.
- ID3D11RenderTargetView and ID3D11DepthStencilView : ID3D11View: own slot 8.
- ID3D11DeviceContext : ID3D11DeviceChild: own slots 7–114; ClearState is slot 110.

The contract registers only the selected method subset in the manifest. A valid inherited slot does not automatically authorize invoking every interface method at that slot.

## Corrections made during source audit

1. ID3D11DeviceContext::PSSetShader was absent from the supplied table. It is required to bind the pixel shader and is registered at slot 9.
2. The supplied b0e06fe0-8192-4e1a-b1ca-36d7410268af is not IID_ID3D11RenderTargetView; it is the shader-resource-view IID. The manifest pins render-target-view IID dfdba067-0b8d-4865-875b-d7b4516cc164. A negative mutation substitutes the incorrect IID and must be rejected.
3. Pointer indirection is represented by closed, typed parameter shapes. A raw void** is never accepted. IDXGISwapChain::GetBuffer exposes a void**-shaped SDK parameter, but TRI-0.2A binds the one permitted ComOut<ID3D11Texture2D> specialization to the exact requested IID. This does not create general pointer-to-pointer support.
4. The COM context method base starts at slot 7 because ID3D11DeviceContext inherits the four ID3D11DeviceChild methods after IUnknown. The swap-chain base starts at slot 8 because it inherits IDXGIObject and IDXGIDeviceSubObject.

## Pinned SDK source provenance

The vtable and IID audit is pinned to Microsoft microsoft/win32metadata commit 91b85c95305645db8495f88c016dde0a1f324aab:

- d3d11.h, Git blob 073a230d38e7ddd0ac00603ffb9950ba672c527a.
- dxgi.h, Git blob ca732a2232a195ee837eec168320fcb32f031525.

The immutable source URLs are recorded in the machine-readable manifest. The IUnknown IID is the standard COM identity; no unknwn.h blob identity is asserted in this source pin. The validator independently compares that IID against its fixed allowlist.

## Ownership model

Ownership effects are explicit contract metadata, not compiler behavior at this stage:

- QueryInterface and registered resource/shader creation/GetBuffer output cells acquire a reference only on success.
- AddRef acquires one reference; Release consumes one owned reference.
- Pipeline setters that retain COM objects are marked as retained pipeline references.
- ClearState is marked as releasing references held by immediate-context pipeline state.
- Map creates a mapping lease only after success; Unmap consumes that lease.

Every method's this pointer is borrowed for the duration of its call. Exact output IID, pointer direction, structure-reference direction and bounded array count are part of the contract.

## Strict validation and adversarial cases

The validator rejects duplicate JSON keys, malformed UTF-8/BOM input, duplicate or malformed IIDs, unknown interfaces/methods, incorrect inheritance slot bases, direct-ordinal/slot/byte-offset mismatches, wrong Win64 register/stack locations, unsigned HRESULT, invalid ULONG/void return semantics, raw void**, mistyped ComOut<T>, pass-by-value structures, unknown manifest properties, malformed pointer/length pairs, unbounded array extents and incorrect ownership effects.

## Deferred gates

- TRI-0.2B defines and independently verifies concrete structure size, alignment, offsets and padding. No D3D11 structure layout is accepted here.
- TRI-0.2C implements only the closed compiler-owned COM type and dispatch model.
- TRI-0.2D proves exact vtable calls and ownership using a separately generated deterministic COM-like probe.
- TRI-0.2E separately qualifies an actual D3D11 indexed geometry draw and GPU output/readback. It must create and bind real vertex/index buffers, input layout, vertex and pixel shaders, execute DrawIndexed, verify pixels, and inspect final executable imports/runtime module closure.

A solid-clear demonstration is not geometry-render evidence. No Engine release, import-boundary conclusion or geometry-rendering acceptance follows from TRI-0.2A.
