#!/usr/bin/env python3
"""Validate exact-head NC.3B.4C.2C Windows HandlerRVA dispatch evidence."""
from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path
from typing import Any

import jsonschema

ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "Build" / "NC3B" / "SEH4C2C" / "c2c-windows-handler-entry-evidence.json"
SCHEMA = ROOT / "Schemas" / "NC3B" / "NC3B4C2C-Windows-HandlerEntry-Evidence-v1.schema.json"
PARENT_SHA = "e124473d9d7402dd977ce30bf5192c56f3125cbd"
APP_CODE = "0xE0530001"
APP_FLAGS = "0x00000081"
DBG_NOT_HANDLED = "0x80010001"
DBG_CONTINUE = "0x00010002"
BREAKPOINT = "0x80000003"
SINGLE_STEP = "0x80000004"
LEAF_SHA256 = "2db31f4e09597946e56e859813bfdad7046d457c32332c3a882654d1e3ffdf67"


def fail(message: str) -> None:
    raise SystemExit(f"C2C evidence validation failed: {message}")


def checked_int(value: Any, label: str) -> int:
    if not isinstance(value, str) or not value.startswith("0x"):
        fail(f"{label} is not a hexadecimal string")
    try:
        return int(value, 16)
    except ValueError:
        fail(f"{label} is not valid hexadecimal")


def event_list(report: dict[str, Any], key: str) -> list[dict[str, Any]]:
    value = report.get(key)
    if not isinstance(value, list) or not value:
        fail(f"{key} is not a non-empty debug-event array")
    return value


def find_events(events: list[dict[str, Any]], predicate) -> list[dict[str, Any]]:
    return [event for event in events if predicate(event)]


def validate_common_run(
    report: dict[str, Any],
    run_name: str,
    expected_entries: int,
    expected_steps: int,
    expected_exit: str,
) -> list[dict[str, Any]]:
    events = event_list(report, run_name + "_debug_events")
    first = report[run_name + "_first_chance"] if run_name != "control" else None
    last = report[run_name + "_last_chance"] if run_name != "control" else None
    child_pid = report[run_name + "_child_process_id"] if run_name == "control" else report[run_name + "_child_process_id"]
    if run_name == "control":
        child_pid = report["control_child_process_id"]
        if report["no_raise_child_exit_code"] != expected_exit:
            fail("no-raise child exit status differs from the expected normal exit")
        if report["no_raise_handler_entries"] != 0:
            fail("no-raise control observed a personality entry")
        if any(event.get("exception_code") == APP_CODE for event in events):
            fail("no-raise control unexpectedly emitted the Sharnou application exception")
    else:
        if run_name == "single":
            child_pid = report["single_child_process_id"]
            exit_code = report["single_child_exit_code"]
            entries = report["single_frame_handler_entries"]
            steps = report["single_frame_single_steps"]
            worker_tid = report["single_native_worker_thread_id"]
            first = report["single_first_chance"]
            last = report["single_last_chance"]
            module_base = checked_int(report["single_target_module_base_hex"], "single target module base")
            handler_rva = checked_int(report["base_handler_rva"], "base HandlerRVA")
            handler_address = checked_int(report["single_handler_address_hex"], "single handler address")
        else:
            child_pid = report["multi_child_process_id"]
            exit_code = report["multi_child_exit_code"]
            entries = report["multi_frame_handler_entries"]
            steps = report["multi_frame_single_steps"]
            worker_tid = report["multi_native_worker_thread_id"]
            first = report["multi_first_chance"]
            last = report["multi_last_chance"]
            module_base = checked_int(report["multi_target_module_base_hex"], "multi target module base")
            handler_rva = checked_int(report["recursive_handler_rva"], "recursive HandlerRVA")
            handler_address = checked_int(report["multi_handler_address_hex"], "multi handler address")
        if exit_code != expected_exit:
            fail(f"{run_name} child exit status differs from the expected unhandled exception exit")
        if entries != expected_entries or steps != expected_steps:
            fail(f"{run_name} handler entry/single-step counters do not match the required counts")
        if handler_address != module_base + handler_rva:
            fail(f"{run_name} HandlerRVA address is not loaded-image-base plus independently parsed RVA")
        if first is None or last is None:
            fail(f"{run_name} first-/last-chance evidence is missing")
        if first["process_id"] != child_pid or last["process_id"] != child_pid:
            fail(f"{run_name} exception evidence does not belong to the isolated child")
        if first["thread_id"] != worker_tid or last["thread_id"] != worker_tid:
            fail(f"{run_name} first/last event thread IDs differ from the native owner worker")
        if first["thread_id"] != last["thread_id"]:
            fail(f"{run_name} first- and last-chance events are from different threads")
        if first["exception_code"] != APP_CODE or last["exception_code"] != APP_CODE:
            fail(f"{run_name} original exception code changed")
        if first["exception_flags"] != APP_FLAGS or last["exception_flags"] != APP_FLAGS:
            fail(f"{run_name} Windows exception-record flags changed")
        if first["parameter_count"] != 3 or last["parameter_count"] != 3:
            fail(f"{run_name} exception parameter count is not three")
        if first["abi_tag_hex"] != "0x534841524E4F5531" or first["generation_cookie_hex"] != "0xC2B1000000000001":
            fail(f"{run_name} original application exception ABI or generation cookie changed")
        if first["envelope_magic_hex"] != "0x564E4553" or first["envelope_version_header_hex"] != "0x00180001":
            fail(f"{run_name} child-local SENV magic/version is invalid")
        if first["envelope_size"] != 24 or first["envelope_flags"] != 0 or first["envelope_cookie_hex"] != "0xC2B1000000000001":
            fail(f"{run_name} child-local SENV size/flags/cookie is invalid")
        if not first["envelope_read_from_child_process"] or last["forwarded_to_windows_as"] != "DBG_EXCEPTION_NOT_HANDLED":
            fail(f"{run_name} did not preserve child-local memory evidence or last-chance forwarding")
        pointer = checked_int(first["envelope_pointer_hex"], f"{run_name} envelope pointer")
        if pointer == 0 or pointer & 7:
            fail(f"{run_name} envelope pointer is null or not 8-byte aligned")

    if report["parent_process_id"] == child_pid:
        fail(f"{run_name} child PID unexpectedly equals parent debugger PID")
    if any(event["process_id"] != child_pid for event in events):
        fail(f"{run_name} debug transcript contains an event from a different process")
    if any(not event["continue_succeeded"] for event in events):
        fail(f"{run_name} contains an unsuccessful ContinueDebugEvent result")
    initial_breaks = [event for event in events if event.get("initial_system_breakpoint_consumed") is True]
    if len(initial_breaks) != 1 or initial_breaks[0].get("exception_code") != BREAKPOINT:
        fail(f"{run_name} did not consume exactly one initial system breakpoint event")

    app_first = [
        (index, event) for index, event in enumerate(events)
        if event.get("exception_code") == APP_CODE and event.get("first_chance") is True
    ]
    app_last = [
        (index, event) for index, event in enumerate(events)
        if event.get("exception_code") == APP_CODE and event.get("first_chance") is False
    ]
    if run_name == "control":
        if app_first or app_last:
            fail("no-raise control has an application first/last-chance event")
        if any(event.get("handler_entry_observed") or event.get("handler_continue_search_verified") for event in events):
            fail("no-raise control entered the personality")
    else:
        if len(app_first) != 1 or len(app_last) != 1:
            fail(f"{run_name} must contain exactly one first- and one last-chance application event")
        if app_first[0][1]["thread_id"] != worker_tid or app_last[0][1]["thread_id"] != worker_tid:
            fail(f"{run_name} original application events are not on the native owner worker")
        if app_first[0][1]["continue_status"] != DBG_NOT_HANDLED or app_last[0][1]["continue_status"] != DBG_NOT_HANDLED:
            fail(f"{run_name} did not forward both original exception events as DBG_EXCEPTION_NOT_HANDLED")
        if app_last[0][0] <= app_first[0][0]:
            fail(f"{run_name} last-chance notification preceded first chance")

        handler_events = [
            (index, event) for index, event in enumerate(events)
            if event.get("handler_entry_observed") is True
        ]
        step_events = [
            (index, event) for index, event in enumerate(events)
            if event.get("handler_continue_search_verified") is True
        ]
        if len(handler_events) != expected_entries or len(step_events) != expected_steps:
            fail(f"{run_name} transcript handler-entry or single-step event count is incorrect")
        expected_address = report["single_handler_address_hex"] if run_name == "single" else report["multi_handler_address_hex"]
        prior_index = app_first[0][0]
        for order, (entry_index, entry_event) in enumerate(handler_events, start=1):
            if entry_index <= prior_index or entry_event.get("exception_address_hex") != expected_address:
                fail(f"{run_name} handler entry {order} has wrong order or address")
            if entry_event.get("continue_status") != DBG_CONTINUE:
                fail(f"{run_name} exact handler INT3 {order} was not consumed with DBG_CONTINUE")
            if entry_event.get("handler_entry_address_hex") != expected_address:
                fail(f"{run_name} handler entry address record differs from the relocated HandlerRVA")
            if entry_event.get("thread_id") != worker_tid or entry_event.get("first_chance") is not True:
                fail(f"{run_name} HandlerRVA INT3 did not belong to the expected native worker first-chance event")
            context = entry_event.get("context_snapshot", {})
            if context.get("context_flags") != "0x00100003" or context.get("context_size") != 1232 or context.get("context_alignment") != 16:
                fail(f"{run_name} handler-entry AMD64 CONTEXT metadata is invalid")
            if context.get("trap_flag_requested") is not True or context.get("set_context_succeeded") is not True:
                fail(f"{run_name} debugger did not successfully request TF before handler execution")
            if (context.get("updated_eflags", 0) & 0x100) == 0 or (context.get("eflags", 0) & 0x100) != 0:
                fail(f"{run_name} handler-entry CONTEXT does not prove the debugger-set TF transition")
            prior_index = entry_index
            step_index, step_event = step_events[order - 1]
            if step_index <= entry_index or step_event.get("continue_status") != DBG_CONTINUE:
                fail(f"{run_name} ContinueSearch single-step {order} is missing/out of order")
            if step_event.get("exception_code") != SINGLE_STEP:
                fail(f"{run_name} handler ContinueSearch did not resume through a single-step event")
            if step_event.get("thread_id") != worker_tid or step_event.get("first_chance") is not True:
                fail(f"{run_name} single-step event did not belong to the native worker first-chance path")
            step_context = step_event.get("context_snapshot", {})
            if step_context.get("rax") != 1 or step_context.get("rip") != expected_address + 5:
                fail(f"{run_name} personality leaf did not return EAX=1 at its RET instruction")
            # Intel SDM: the processor clears EFLAGS.TF before invoking the #DB handler.
            # EXCEPTION_SINGLE_STEP plus RIP/EAX prove the instruction retired; the captured
            # event context must therefore show TF clear, not set.
            if (step_context.get("eflags", 0) & 0x100) != 0:
                fail(f"{run_name} single-step context unexpectedly retained TF after #DB delivery")
            if step_context.get("trap_flag_requested") is not False or step_context.get("set_context_succeeded") is not True:
                fail(f"{run_name} debugger did not successfully clear TF before continuing the single-step event")
            if (step_context.get("updated_eflags", 0) & 0x100) != 0:
                fail(f"{run_name} debugger's updated CONTEXT still has TF set")
            if step_event.get("continue_status") != DBG_CONTINUE or step_event.get("continue_succeeded") is not True:
                fail(f"{run_name} did not consume the exact C2C single-step event")
            prior_index = step_index
        if app_last[0][0] <= prior_index:
            fail(f"{run_name} last-chance application event preceded the last personality return")
    return events


def main() -> int:
    if not EVIDENCE.is_file() or not SCHEMA.is_file():
        fail("C2C evidence report or schema file is missing")
    try:
        report = json.loads(EVIDENCE.read_text(encoding="utf-8"))
        schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
        jsonschema.Draft202012Validator.check_schema(schema)
        jsonschema.validate(instance=report, schema=schema)
    except Exception as exc:
        fail(str(exc))

    expected = os.environ.get("SHARNOU_EXACT_HEAD_SHA", "")
    if not expected:
        fail("SHARNOU_EXACT_HEAD_SHA is not set by the exact-head workflow")
    try:
        actual = subprocess.run(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"],
            check=True, capture_output=True, text=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as exc:
        fail(f"could not establish checked-out exact source SHA: {exc}")
    if actual != expected or report["source_commit"] != actual or report["workflow_commit"] != actual:
        fail("source report, workflow report and checked-out exact head do not match")
    if report["c2b2_report_head"] != actual or report["c2b2_report_result"] != "PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED":
        fail("C2B.2 predecessor evidence is not bound to this C2C exact head")
    if report["implementation_parent_commit"] != PARENT_SHA:
        fail("C2C implementation parent differs from the exact qualified C2B.2 commit")
    if report["c2b2_final_pe_sha256"] != report["c2b1_base_pe_sha256"]:
        fail("C2B.2 evidence PE hash differs from independently admitted C2B.1 image")
    if report["total"] != report["passed"] + report["failed"] or report["passed"] != report["total"]:
        fail("assertion accounting is inconsistent or contains failures")
    if report["personality_leaf_bytes_hex"] != "b801000000c3" or report["personality_leaf_sha256"] != LEAF_SHA256:
        fail("native C1 personality leaf bytes or digest changed")
    if report["base_handler_data_size_bytes"] != 32 or report["base_handler_scope_count"] != 0:
        fail("base image is not the qualified 32-byte zero-scope EHANDLER contract")
    if report["recursive_handler_data_size_bytes"] != 32 or report["recursive_handler_scope_count"] != 0:
        fail("recursive image is not the qualified 32-byte zero-scope EHANDLER contract")
    if report["recursive_owner_self_call_count"] != 1:
        fail("recursive image does not carry exactly one source-bound owner self-call edge")
    if report["single_native_worker_thread_id"] != report["single_exception_thread_id"] or report["multi_native_worker_thread_id"] != report["multi_exception_thread_id"]:
        fail("native worker thread identities do not match the original RaiseException thread")
    if not report["no_raise_module_identity_verified"] or not report["single_module_identity_verified"] or not report["multi_module_identity_verified"]:
        fail("a child DLL image/owner export/IAT identity check failed")

    control = validate_common_run(report, "control", 0, 0, "0x00000000")
    single = validate_common_run(report, "single", 1, 1, "0xE0530001")
    multi = validate_common_run(report, "multi", 2, 2, "0xE0530001")

    if report["no_raise_handler_entries"] != 0:
        fail("no-raise control handler-entry counter is nonzero")
    if report["single_frame_handler_entries"] != 1 or report["single_frame_single_steps"] != 1:
        fail("single-frame handler entry/single-step counters are incorrect")
    if report["multi_frame_handler_entries"] != 2 or report["multi_frame_single_steps"] != 2:
        fail("multi-frame handler entry/single-step counters are incorrect")
    if report["on_disk_pe_modified"] or not report["runtime_child_memory_patch_only"]:
        fail("C2C test modified the on-disk PE or failed to declare child-memory-only instrumentation")
    if report["direct_personality_call_used"]:
        fail("the personality was directly invoked instead of entered by Windows frame-based dispatch")

    disabled_must_remain = (
        "catch_transfer_enabled", "cleanup_execution_enabled", "cpuid_executed", "xgetbv_executed",
    )
    if any(report[name] for name in disabled_must_remain):
        fail("C2C crossed its catch-transfer, cleanup, CPUID or XGETBV boundary")
    if not report["handler_entry_observed"] or not report["dispatcher_invocation_enabled"] or not report["native_dispatch_enabled"]:
        fail("C2C evidence does not record its test-fixture dispatcher-entry result")
    if not report["test_fixture_only_dispatch_enabled"] or report["production_dispatch_enabled"]:
        fail("C2C native dispatch is not confined to the isolated test fixture")

    base_rva = checked_int(report["base_handler_rva"], "base HandlerRVA")
    recursive_rva = checked_int(report["recursive_handler_rva"], "recursive HandlerRVA")
    if checked_int(report["single_handler_address_hex"], "single handler address") != checked_int(report["single_target_module_base_hex"], "single module base") + base_rva:
        fail("single-frame breakpoint does not equal loaded image base plus HandlerRVA")
    if checked_int(report["multi_handler_address_hex"], "multi handler address") != checked_int(report["multi_target_module_base_hex"], "multi module base") + recursive_rva:
        fail("recursive-frame breakpoint does not equal loaded image base plus HandlerRVA")

    print(
        "PASS: NC.3B.4C.2C schema, exact-head/predecessor binding, raw HandlerRVA relocation, "
        "single/recursive Windows EHANDLER entry, ContinueSearch, event forwarding and disabled boundaries"
    )
    print(
        f"C2C assertions: {report['passed']} PASS / {report['failed']} FAIL; "
        f"single entries={report['single_frame_handler_entries']}; multi entries={report['multi_frame_handler_entries']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
