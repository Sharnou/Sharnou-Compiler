# pe-header-audit

Purpose: independently validate every compiler-generated Windows executable.

Audit invariants:
- Bounded DOS/PE signatures, COFF and optional-header reads.
- AMD64 0x8664; PE32+ 0x020B; deterministic timestamp zero; DllCharacteristics 0x8140.
- Section alignment 0x1000; file alignment 0x200; exact ordered sections .text/.rdata/.idata/.reloc/.pdata/.xdata.
- Entry-point RVA resolves inside .text; raw/virtual extents are aligned and bounded.
- Import, relocation and exception directories are present and map to the expected sections.
- DLL/API names, ILT/IAT slots, DIR64 relocation and .pdata/.xdata unwind metadata pass Tools/SharnouPEVerify.ps1.

Procedure: independently parse Stage1/Stage2/Stage3 headers, then execute the PE verifier on every image. Never treat compiler self-reporting or file hashes as PE validity.

Fail closed on missing images, unbounded fields, unexpected sections/imports, malformed relocations/unwind, or a verifier failure. Preserve image hashes, sizes, header values and verifier output.
