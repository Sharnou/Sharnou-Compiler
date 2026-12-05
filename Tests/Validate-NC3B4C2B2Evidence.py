#!/usr/bin/env python3
"""Validate NC.3B.4C.2B.2 Windows debugger evidence and exact-head binding."""
from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

try:
    import jsonschema
except ImportError as exc:  # The parent C2B.1 workflow installs its pinned validator.
    raise SystemExit(f"jsonschema is required by the existing Windows qualification workflow: {exc}")

ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "Build" / "NC3B" / "SEH4C2B2" / "c2b2-windows-raiseexception-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C2B2-Windows-RaiseException-Evidence-v1.schema.json"


def fail(message: str) -> None:
    raise SystemExit(f"C2B.2 evidence validation failed: {message}")


def main() -> int:
    if not EVIDENCE.is_file() or not SCHEMA.is_file():
        fail("evidence or schema file is missing")
    try:
        report = json.loads(EVIDENCE.read_text(encoding="utf-8"))
        schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
        jsonschema.Draft202012Validator.check_schema(schema)
        jsonschema.validate(instance=report, schema=schema)
    except Exception as exc:
        fail(str(exc))

    expected = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "")
    try:
        actual = subprocess.run(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"],
            check=True, capture_output=True, text=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        fail(f"could not establish checked-out source head: {exc}")
    if not expected or actual != expected:
        fail("workflow SHA does not match the checked-out exact source SHA")
    if report["source_commit"] != actual or report["workflow_commit"] != actual:
        fail("evidence does not bind both source and workflow to the exact head")
    if report["total"] != report["passed"] + report["failed"] or report["passed"] != report["total"]:
        fail("assertion accounting is inconsistent or contains failures")

    if report["c2b1_parent_commit"] != "4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a":
        fail("C2B.1 parent commit is not the independently qualified source head")
    if report["no_raise_control_exit_code"] != "0x00000000" or report["no_raise_control_application_exceptions"] != 0:
        fail("no-raise child control did not load and exit cleanly")
    if report["parent_process_id"] < 1:
        fail("parent debugger process identity is missing")
    if report["child_process_id"] != report["child_marker_process_id"]:
        fail("child marker process identity differs from DEBUG_EVENT process identity")
    if report["child_exit_code"] == "0x00000000":
        fail("unhandled noncontinuable child unexpectedly exited successfully")
    if report["first_chance"]["process_id"] != report["child_process_id"]:
        fail("first-chance event is not from the isolated child")
    if report["last_chance"]["process_id"] != report["child_process_id"]:
        fail("last-chance event is not from the isolated child")
    if report["first_chance"]["thread_id"] != report["last_chance"]["thread_id"]:
        fail("first-chance and last-chance notifications are not from the same thread")
    if report["native_worker_thread_id"] != report["exception_thread_id"]:
        fail("application exception did not originate on the recorded native owner worker thread")
    if report["first_chance"]["thread_id"] != report["native_worker_thread_id"]:
        fail("first-chance event is not from the native worker thread")
    if report["last_chance"]["thread_id"] != report["native_worker_thread_id"]:
        fail("last-chance event is not from the native worker thread")
    if report["owner_call_mechanism"] != "CREATE_THREAD_NATIVE_X64_ABI_TRAMPOLINE":
        fail("owner export was not invoked through the isolated native x64 ABI trampoline")
    if report["native_thread_thunk_bytes"] != 24 or report["native_thread_thunk_sha256"] != "f656696842c9f5b88394e1b0c2e49cb7f753e04baf6a7d81fdc4f813fd6b7251":
        fail("native x64 ABI thunk evidence is incomplete")
    if report["application_exception_flags"] != "0x00000001":
        fail("C2B.1 RaiseException callsite input flags are not EXCEPTION_NONCONTINUABLE")
    if report["first_chance"]["exception_flags"] != "0x00000081" or report["last_chance"]["exception_flags"] != "0x00000081":
        fail("Windows EXCEPTION_RECORD must contain EXCEPTION_NONCONTINUABLE plus observed EXCEPTION_SOFTWARE_ORIGINATE")

    application_events = [
        event for event in report["debug_events"]
        if event.get("exception_code") == "0xE0530001"
    ]
    if len(application_events) != 2:
        fail("expected exactly one first-chance and one last-chance application event")
    if [event.get("first_chance") for event in application_events] != [True, False]:
        fail("application debug events are not ordered first-chance then last-chance")
    if any(event.get("continue_status") != "0x80010001" or not event.get("continue_succeeded")
           for event in application_events):
        fail("an application exception event was not forwarded with DBG_EXCEPTION_NOT_HANDLED")
    if any(event.get("exception_flags") != "0x00000081" for event in application_events):
        fail("captured Windows EXCEPTION_RECORD flags do not match the qualified software noncontinuable exception")

    module_base = int(report["child_module_base_hex"], 16)
    image_size = report["child_image_size"]
    owner_export = int(report["child_owner_export_hex"], 16)
    iat_rva = int(report["iat_rva"], 16)
    iat_address = int(report["child_iat_address_hex"], 16)
    iat_target = int(report["child_iat_target_hex"], 16)
    kernel32_target = int(report["child_kernel32_raiseexception_hex"], 16)
    if not (module_base <= owner_export < module_base + image_size):
        fail("PersonalityHandlerOwner export does not belong to the loaded DLL image")
    if not report["owner_export_within_loaded_image"] or not report["owner_call_requested"]:
        fail("child did not record the expected exported owner invocation request")
    if module_base + iat_rva != iat_address or iat_target != kernel32_target:
        fail("loaded module base, IAT RVA, child IAT slot and Kernel32 export do not agree")
    envelope_pointer = int(report["first_chance"]["envelope_pointer_hex"], 16)
    if envelope_pointer == 0 or (envelope_pointer & 7):
        fail("child-local envelope pointer is null or not ULONG_PTR-aligned")

    disabled = (
        "handler_entry_observed", "dispatcher_invocation_enabled", "native_dispatch_enabled",
        "catch_transfer_enabled", "cleanup_execution_enabled", "cpuid_executed", "xgetbv_executed",
    )
    if any(report[name] for name in disabled):
        fail("C2B.2 crossed a prohibited handler-entry, dispatch, catch, cleanup or CPUID/XGETBV boundary")

    print(
        "PASS: NC.3B.4C.2B.2 evidence schema, exact-head binding, "
        "real Windows first/last-chance forwarding, child-local envelope, and IAT resolution"
    )
    print(
        f"C2B.2 assertions: {report['passed']} PASS / {report['failed']} FAIL; "
        f"child PID={report['child_process_id']}; exception TID={report['exception_thread_id']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
