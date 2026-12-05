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
    child_pid = report["control_child_process_id"] if run_name == "control" else report[f"{run_name}_child_process_id"]

    # Every debug event uses explicit booleans. A null is not acceptable evidence.
    boolean_fields = (
        "application_exception_forwarded", "unrelated_exception_forwarded",
        "initial_system_breakpoint_consumed", "handler_entry_observed",
        "handler_instruction_step_verified", "handler_continue_search_verified",
        "on_disk_image_modified", "continue_succeeded",
    )
    for index, event in enumerate(events):
        for field in boolean_fields:
            if not isinstance(event.get(field), bool):
                fail(f"{run_name} debug event {index} has missing/non-boolean {field}")
        if event["process_id"] != child_pid:
            fail(f"{run_name} debug transcript contains an event from a different process")
        if not event["continue_succeeded"]:
            fail(f"{run_name} contains an unsuccessful ContinueDebugEvent result")
        if event["on_disk_image_modified"]:
            fail(f"{run_name} reports an on-disk image modification")
        if event["application_exception_forwarded"] and event.get("exception_code") != APP_CODE:
            fail(f"{run_name} marks a non-application event as an application exception forward")
        if event["handler_entry_observed"] and event["handler_instruction_step_verified"]:
            fail(f"{run_name} conflates the handler INT3 with a post-MOV single-step")
        if event["handler_instruction_step_verified"] and event["handler_continue_search_verified"]:
            fail(f"{run_name} conflates the post-MOV and post-RET single-step events")

    if report["parent_process_id"] == child_pid:
        fail(f"{run_name} child PID unexpectedly equals parent debugger PID")

    initial_breaks = [
        (index, event) for index, event in enumerate(events)
        if event["initial_system_breakpoint_consumed"]
    ]
    if len(initial_breaks) != 1 or initial_breaks[0][1].get("exception_code") != BREAKPOINT:
        fail(f"{run_name} did not consume exactly one initial system breakpoint event")
    if initial_breaks[0][1]["continue_status"] != DBG_CONTINUE:
        fail(f"{run_name} initial system breakpoint was not consumed with DBG_CONTINUE")

    app_first = [
        (index, event) for index, event in enumerate(events)
        if event.get("exception_code") == APP_CODE and event.get("first_chance") is True
    ]
    app_last = [
        (index, event) for index, event in enumerate(events)
        if event.get("exception_code") == APP_CODE and event.get("first_chance") is False
    ]

    if run_name == "control":
        if report["no_raise_child_exit_code"] != expected_exit:
            fail("no-raise child exit status differs from the expected normal exit")
        if report["no_raise_handler_entries"] != 0:
            fail("no-raise control observed a personality entry")
        if app_first or app_last:
            fail("no-raise control has an application first/last-chance event")
        if any(event["handler_entry_observed"] or event["handler_instruction_step_verified"] or
               event["handler_continue_search_verified"] for event in events):
            fail("no-raise control entered or stepped the personality")
        if any(event["application_exception_forwarded"] for event in events):
            fail("no-raise control forwarded a Sharnou application exception")
        return events

    if run_name == "single":
        exit_code = report["single_child_exit_code"]
        entries = report["single_frame_handler_entries"]
        instruction_steps = report["single_frame_instruction_steps"]
        total_steps = report["single_frame_single_steps"]
        returns = report["single_frame_continue_search_returns"]
        worker_tid = report["single_native_worker_thread_id"]
        first = report["single_first_chance"]
        last = report["single_last_chance"]
        module_base = checked_int(report["single_target_module_base_hex"], "single target module base")
        handler_rva = checked_int(report["base_handler_rva"], "base HandlerRVA")
        handler_address = checked_int(report["single_handler_address_hex"], "single handler address")
    else:
        exit_code = report["multi_child_exit_code"]
        entries = report["multi_frame_handler_entries"]
        instruction_steps = report["multi_frame_instruction_steps"]
        total_steps = report["multi_frame_single_steps"]
        returns = report["multi_frame_continue_search_returns"]
        worker_tid = report["multi_native_worker_thread_id"]
        first = report["multi_first_chance"]
        last = report["multi_last_chance"]
        module_base = checked_int(report["multi_target_module_base_hex"], "multi target module base")
        handler_rva = checked_int(report["recursive_handler_rva"], "recursive HandlerRVA")
        handler_address = checked_int(report["multi_handler_address_hex"], "multi handler address")

    if exit_code != expected_exit:
        fail(f"{run_name} child exit status differs from the expected unhandled exception exit")
    if entries != expected_entries or instruction_steps != expected_entries or returns != expected_entries:
        fail(f"{run_name} handler/MOV/RET counts do not match the required frame count")
    if total_steps != expected_steps or total_steps != instruction_steps + returns:
        fail(f"{run_name} total single-step count is not exactly one MOV and one RET trap per frame")
    if handler_address != module_base + handler_rva:
        fail(f"{run_name} HandlerRVA address is not loaded-image-base plus independently parsed RVA")
    if first is None or last is None:
        fail(f"{run_name} first-/last-chance evidence is missing")
    if first["process_id"] != child_pid or last["process_id"] != child_pid:
        fail(f"{run_name} exception evidence does not belong to the isolated child")
    if first["thread_id"] != worker_tid or last["thread_id"] != worker_tid or first["thread_id"] != last["thread_id"]:
        fail(f"{run_name} first/last event thread IDs differ from the native owner worker")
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
    pointer = checked_int(first["envelope_pointer_hex"], f"{run_name} envelope pointer")
    if pointer == 0 or pointer & 7 or not first["envelope_read_from_child_process"]:
        fail(f"{run_name} envelope pointer/read proof is invalid")
    if last["forwarded_to_windows_as"] != "DBG_EXCEPTION_NOT_HANDLED":
        fail(f"{run_name} last-chance exception was not forwarded")

    if len(app_first) != 1 or len(app_last) != 1:
        fail(f"{run_name} must contain exactly one first- and one last-chance application event")
    first_index, first_event = app_first[0]
    last_index, last_event = app_last[0]
    if first_event["thread_id"] != worker_tid or last_event["thread_id"] != worker_tid:
        fail(f"{run_name} original application events are not on the native owner worker")
    if first_event["continue_status"] != DBG_NOT_HANDLED or last_event["continue_status"] != DBG_NOT_HANDLED:
        fail(f"{run_name} did not forward both original exception events as DBG_EXCEPTION_NOT_HANDLED")
    if not first_event["application_exception_forwarded"] or not last_event["application_exception_forwarded"]:
        fail(f"{run_name} original first-/last-chance events lack explicit forwarding evidence")
    if last_index <= first_index:
        fail(f"{run_name} last-chance notification preceded first chance")
    if sum(event["application_exception_forwarded"] for event in events) != 2:
        fail(f"{run_name} did not mark exactly two application exception forwards")

    handler_events = [
        (index, event) for index, event in enumerate(events)
        if event["handler_entry_observed"]
    ]
    instruction_events = [
        (index, event) for index, event in enumerate(events)
        if event["handler_instruction_step_verified"]
    ]
    return_events = [
        (index, event) for index, event in enumerate(events)
        if event["handler_continue_search_verified"]
    ]
    if len(handler_events) != expected_entries or len(instruction_events) != expected_entries or len(return_events) != expected_entries:
        fail(f"{run_name} must contain exactly {expected_entries} handler entries, MOV steps and RET returns")

    prior_index = first_index
    for order, ((entry_index, entry), (instruction_index, instruction), (return_index, ret)) in enumerate(
        zip(handler_events, instruction_events, return_events), start=1
    ):
        if not (prior_index < entry_index < instruction_index < return_index < last_index):
            fail(f"{run_name} frame {order} event order must be app-first, HandlerRVA, MOV-step, RET-step, app-last")
        if entry.get("exception_code") != BREAKPOINT or entry.get("first_chance") is not True:
            fail(f"{run_name} frame {order} handler event is not a first-chance breakpoint")
        if entry.get("exception_address_hex") != f"0x{handler_address:016X}" or entry.get("handler_entry_address_hex") != f"0x{handler_address:016X}":
            fail(f"{run_name} frame {order} breakpoint is not the exact relocated HandlerRVA")
        if entry.get("handler_entry_rsp_hex") is None or entry.get("handler_return_address_hex") is None:
            fail(f"{run_name} frame {order} lacks captured entry RSP or dispatcher return address")
        entry_rsp = checked_int(entry["handler_entry_rsp_hex"], f"{run_name} frame {order} entry RSP")
        return_address = checked_int(entry["handler_return_address_hex"], f"{run_name} frame {order} return address")
        if entry_rsp & 0xF != 8 or return_address == 0:
            fail(f"{run_name} frame {order} has an invalid Windows x64 entry stack or return address")
        if entry.get("continue_status") != DBG_CONTINUE or not entry.get("continue_succeeded"):
            fail(f"{run_name} frame {order} exact HandlerRVA INT3 was not consumed")
        if entry.get("thread_id") != worker_tid:
            fail(f"{run_name} frame {order} handler-entry event is not from the native worker")
        entry_context = entry.get("context_snapshot", {})
        if entry_context.get("context_flags") != "0x00100003" or entry_context.get("context_size") != 1232 or entry_context.get("context_alignment") != 16:
            fail(f"{run_name} frame {order} handler-entry AMD64 CONTEXT metadata is invalid")
        if entry_context.get("rsp") != entry_rsp or entry_context.get("trap_flag_requested") is not True or entry_context.get("set_context_succeeded") is not True:
            fail(f"{run_name} frame {order} did not capture its native entry stack and set TF")
        if (entry_context.get("eflags", 0) & 0x100) != 0 or (entry_context.get("updated_eflags", 0) & 0x100) == 0:
            fail(f"{run_name} frame {order} entry context does not prove TF was enabled")

        if instruction.get("exception_code") != SINGLE_STEP or instruction.get("exception_address_hex") != f"0x{handler_address + 5:016X}":
            fail(f"{run_name} frame {order} MOV instruction single-step is not at HandlerRVA+5")
        if instruction.get("thread_id") != worker_tid or instruction.get("first_chance") is not True:
            fail(f"{run_name} frame {order} MOV single-step is not from the native worker first-chance path")
        if instruction.get("continue_status") != DBG_CONTINUE or not instruction.get("continue_succeeded"):
            fail(f"{run_name} frame {order} MOV single-step was not consumed")
        if not instruction.get("trap_flag_requested", False) and instruction.get("context_snapshot", {}).get("trap_flag_requested") is not True:
            fail(f"{run_name} frame {order} did not re-enable TF after MOV")
        mov_context = instruction.get("context_snapshot", {})
        if mov_context.get("rax", 0) & 0xFFFFFFFF != 1 or mov_context.get("rip") != handler_address + 5 or mov_context.get("rsp") != entry_rsp:
            fail(f"{run_name} frame {order} MOV EAX,1 register/stack state is incorrect")
        if (mov_context.get("eflags", 0) & 0x100) != 0 or (mov_context.get("updated_eflags", 0) & 0x100) == 0:
            fail(f"{run_name} frame {order} MOV single-step did not re-arm TF for RET")
        if instruction.get("handler_entry_rsp_hex") != entry["handler_entry_rsp_hex"] or instruction.get("handler_return_address_hex") != entry["handler_return_address_hex"]:
            fail(f"{run_name} frame {order} MOV-step linkage differs from its handler entry")

        if ret.get("exception_code") != SINGLE_STEP or ret.get("exception_address_hex") != f"0x{return_address:016X}":
            fail(f"{run_name} frame {order} RET completion single-step does not identify the saved dispatcher return")
        if ret.get("thread_id") != worker_tid or ret.get("first_chance") is not True:
            fail(f"{run_name} frame {order} RET completion is not from the native worker first-chance path")
        if ret.get("continue_status") != DBG_CONTINUE or not ret.get("continue_succeeded"):
            fail(f"{run_name} frame {order} RET completion single-step was not consumed")
        ret_context = ret.get("context_snapshot", {})
        if ret_context.get("rip") != return_address or ret_context.get("rsp") != entry_rsp + 8 or ret_context.get("rax", 0) & 0xFFFFFFFF != 1:
            fail(f"{run_name} frame {order} RET did not return to the captured Windows dispatcher continuation")
        if (ret_context.get("eflags", 0) & 0x100) != 0 or ret_context.get("trap_flag_requested") is not False or (ret_context.get("updated_eflags", 0) & 0x100) != 0:
            fail(f"{run_name} frame {order} RET completion did not leave TF disabled")
        if ret.get("handler_entry_rsp_hex") != entry["handler_entry_rsp_hex"] or ret.get("handler_return_address_hex") != entry["handler_return_address_hex"]:
            fail(f"{run_name} frame {order} RET-step linkage differs from its handler entry")
        prior_index = return_index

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
    single = validate_common_run(report, "single", 1, 2, "0xE0530001")
    multi = validate_common_run(report, "multi", 2, 4, "0xE0530001")

    if report["no_raise_handler_entries"] != 0:
        fail("no-raise control handler-entry counter is nonzero")
    if (report["single_frame_handler_entries"], report["single_frame_instruction_steps"],
        report["single_frame_single_steps"], report["single_frame_continue_search_returns"]) != (1, 1, 2, 1):
        fail("single-frame HandlerRVA/MOV/RET counters are incorrect")
    if (report["multi_frame_handler_entries"], report["multi_frame_instruction_steps"],
        report["multi_frame_single_steps"], report["multi_frame_continue_search_returns"]) != (2, 2, 4, 2):
        fail("multi-frame HandlerRVA/MOV/RET counters are incorrect")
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
