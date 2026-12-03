"""Closed CPUID signature field decoder used by the A3.2 source-transcription audit.

This module decodes CPUID.(EAX=1):EAX processor-signature bit fields.
It is a validation helper, not compiler or runtime code.
"""
from __future__ import annotations

import re
from typing import Any

_SIGNATURE_RE = re.compile(r"^0[xX]([0-9a-fA-F]{1,8})$")


def decode_cpuid_signature(signature: str) -> dict[str, Any]:
    """Decode the eight architectural CPUID signature fields and normalized family/model."""
    if not isinstance(signature, str):
        raise TypeError("CPUID signature must be a string.")
    match = _SIGNATURE_RE.fullmatch(signature)
    if match is None:
        raise ValueError(f"Invalid CPUID signature literal: {signature!r}")

    value = int(match.group(1), 16)
    reserved_31_28 = (value >> 28) & 0xF
    extended_family_27_20 = (value >> 20) & 0xFF
    extended_model_19_16 = (value >> 16) & 0xF
    reserved_15_14 = (value >> 14) & 0x3
    processor_type_13_12 = (value >> 12) & 0x3
    family_code_11_8 = (value >> 8) & 0xF
    model_number_7_4 = (value >> 4) & 0xF
    stepping_id_3_0 = value & 0xF

    normalized_family = (
        family_code_11_8 + extended_family_27_20
        if family_code_11_8 == 0xF
        else family_code_11_8
    )
    normalized_model = (
        (extended_model_19_16 << 4) | model_number_7_4
        if family_code_11_8 in (0x6, 0xF)
        else model_number_7_4
    )

    return {
        "reserved_31_28": reserved_31_28,
        "extended_family_27_20": extended_family_27_20,
        "extended_model_19_16": extended_model_19_16,
        "reserved_15_14": reserved_15_14,
        "processor_type_13_12": processor_type_13_12,
        "family_code_11_8": family_code_11_8,
        "model_number_7_4": model_number_7_4,
        "stepping_id_3_0": stepping_id_3_0,
        "normalized_family": normalized_family,
        "normalized_model": normalized_model,
    }
