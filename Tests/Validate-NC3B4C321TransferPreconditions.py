#!/usr/bin/env python3
"""Independent Windows verifier for NC.3B.4C.3.2.1; never calls RtlUnwindEx."""
from __future__ import annotations
import ctypes, hashlib, json, os, pathlib, struct, sys
try:
    import jsonschema
except ImportError as exc:
    raise SystemExit(f"jsonschema missing from the pinned validation environment: {exc}")

ROOT=pathlib.Path(__file__).resolve().parents[1]
BUILD=ROOT/"Build"/"NC3B"/"SEH4C321"
REPORT=BUILD/"c3-2-1-transfer-preconditions-evidence.json"
SCHEMA=ROOT/"Schemas"/"NC3B"/"NC3B4C321-TransferPreconditions-Evidence-v1.schema.json"
CALLBACK=BUILD/"c3-2-1-live-callback-preconditions.json"
C31=ROOT/"Build"/"NC3B"/"SEH4C31"/"c3-1-catch-scope-selection-evidence.json"
C30=ROOT/"Build"/"NC3B"/"SEH4C3"/"c3-api-import-admission-evidence.json"
PE=BUILD/"TransferAbiOwner.dll"
SIDECAR=pathlib.Path(str(PE)+".native-seh-rtlunwindex-callsite.json")
LEDGER=pathlib.Path(str(PE)+".nc3b3a.json")
C31_SHA="5a7bf45c601f0f3895942fa6adc0bb8d671fb774"
C30_SHA="db0732c287f7739007eaa447ae27bef44b52fe9f"
C2C_SHA="2035d416bc5997175ad9a6f126fd1832d0db5dd9"
PREFIX="48b9666666665555555548ba222222221111111149b888888888777777774883ec304c894424204989c84889d148ba444444443333333349b931554f4e5241485331c04889442428"
SUFFIX="4883c43031c0"
SENTINEL="0x534841524E4F5531"

def fail(message:str)->None: raise SystemExit("C3.2.1 independent verification FAILED: "+message)
def digest(path:pathlib.Path)->str: return hashlib.sha256(path.read_bytes()).hexdigest()
def load(path:pathlib.Path):
    try: return json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc: fail(f"invalid JSON {path}: {exc}")
def u64(value:str,label:str)->int:
    if not isinstance(value,str) or len(value)!=18 or not value.startswith("0x"): fail(label+" must be 16-digit hex")
    try: return int(value[2:],16)
    except ValueError: fail(label+" invalid hexadecimal")
def parse_pe(data:bytes):
    if len(data)<512 or data[:2]!=b"MZ": fail("missing MZ")
    peoff=struct.unpack_from("<I",data,0x3c)[0]
    if peoff<0x40 or peoff+24>len(data) or data[peoff:peoff+4]!=b"PE\0\0": fail("invalid PE header")
    machine,nsec,_,_,_,optsize=struct.unpack_from("<HHIIIH",data,peoff+4)
    if machine!=0x8664: fail("machine is not AMD64")
    opt=peoff+24
    if optsize<0xf0 or opt+optsize>len(data) or struct.unpack_from("<H",data,opt)[0]!=0x20b: fail("not valid PE32+")
    imagebase=struct.unpack_from("<Q",data,opt+24)[0]
    image_size=struct.unpack_from("<I",data,opt+56)[0]
    imp_rva,imp_size=struct.unpack_from("<II",data,opt+120)
    iat_rva,iat_size=struct.unpack_from("<II",data,opt+208)
    sec_table=opt+optsize
    if sec_table+nsec*40>len(data): fail("truncated section table")
    sections=[]
    for i in range(nsec):
        p=sec_table+i*40
        name=data[p:p+8].split(b"\0",1)[0].decode("ascii","replace")
        vsize,rva,rawsize,rawptr=struct.unpack_from("<IIII",data,p+8)
        chars=struct.unpack_from("<I",data,p+36)[0]
        sections.append((name,vsize,rva,rawsize,rawptr,chars))
    def rvaoff(rva:int,size:int)->int:
        if size<=0 or rva<0 or rva+size>0xffffffff: fail("RVA extent overflow or zero")
        for _,_,start,rawsize,rawptr,_ in sections:
            if rva>=start and rva+size<=start+rawsize:
                off=rawptr+rva-start
                if off+size>len(data): fail("RVA maps outside file")
                return off
        fail(f"RVA 0x{rva:08x}+0x{size:x} not raw-file-backed")
    def asciiz(off:int,limit:int)->str:
        if off<0 or off>=len(data): fail("string offset outside file")
        end=data.find(b"\0",off,min(len(data),off+limit))
        if end<0: fail("unterminated import name")
        return data[off:end].decode("ascii")
    if not imp_rva or imp_size<40 or not iat_rva or iat_size<8: fail("import directories absent")
    imp=rvaoff(imp_rva,imp_size)
    desc=[];term=False
    for i in range(64):
        p=imp+i*20
        if p+20>len(data): fail("import descriptor table bounds")
        oft,timestamp,forwarder,name_rva,first=struct.unpack_from("<IIIII",data,p)
        if not any((oft,timestamp,forwarder,name_rva,first)): term=True;break
        if not oft or not name_rva or not first: fail("partially-null import descriptor")
        dll=asciiz(rvaoff(name_rva,1),260)
        ilt=rvaoff(oft,8);iat=rvaoff(first,8);symbols=[];thunkterm=False
        for j in range(128):
            lookup=struct.unpack_from("<Q",data,ilt+j*8)[0]
            iatvalue=struct.unpack_from("<Q",data,iat+j*8)[0]
            if lookup==0 and iatvalue==0: thunkterm=True;break
            if not lookup or not iatvalue or (lookup>>63) or lookup>0xffffffff: fail("ordinal/malformed import thunk")
            nameoff=rvaoff(lookup,3)
            if struct.unpack_from("<H",data,nameoff)[0]!=0: fail("unexpected import hint")
            symbols.append((asciiz(nameoff+2,256),first+j*8))
        if not thunkterm: fail("missing ILT/IAT terminator")
        desc.append((dll,first,symbols))
    if not term or len(desc)!=1 or desc[0][0]!="KERNEL32.dll": fail("expected one KERNEL32 descriptor and null terminator")
    names=[s[0] for s in desc[0][2]]
    if names!=["RaiseException","RtlUnwindEx"]: fail(f"unexpected imports {names}")
    if iat_rva!=desc[0][1] or iat_size!=0x18 or imp_size!=0x28: fail("import/IAT directory extent mismatch")
    return {"imagebase":imagebase,"imagesize":image_size,"sections":sections,"imp_rva":imp_rva,"imp_size":imp_size,
            "iat_rva":iat_rva,"iat_size":iat_size,"imports":desc[0][2],"rvaoff":rvaoff}

def main()->None:
    if os.name!="nt" or os.environ.get("PROCESSOR_ARCHITECTURE")!="AMD64": fail("requires Windows AMD64")
    for path in (REPORT,SCHEMA,CALLBACK,C31,C30,PE,SIDECAR,LEDGER):
        if not path.is_file(): fail("missing "+str(path.relative_to(ROOT)))
    report=load(REPORT);schema=load(SCHEMA)
    jsonschema.Draft202012Validator.check_schema(schema)
    errors=list(jsonschema.Draft202012Validator(schema).iter_errors(report))
    if errors: fail("closed schema: "+"; ".join(e.message for e in errors[:8]))
    head=os.popen("git rev-parse HEAD").read().strip()
    expected=os.environ.get("SHARNOU_EXACT_HEAD_SHA",head)
    if head!=expected or report["source_commit"]!=head or report["workflow_commit"]!=head: fail("source/workflow exact-head SHA mismatch")
    if (report["qualified_c31_commit"],report["qualified_c30_commit"],report["qualified_c2c_commit"])!=(C31_SHA,C30_SHA,C2C_SHA): fail("accepted ancestor SHA mismatch")
    c31=load(C31);c30=load(C30);live=load(CALLBACK);side=load(SIDECAR);ledger=load(LEDGER)
    if c31.get("source_commit")!=head or c31.get("workflow_commit")!=head or c31.get("failed")!=0 or c31.get("result")!="PASS_C31_CATCH_SCOPE_SELECTION": fail("C3.1 inherited exact-head pass missing")
    if c30.get("source_commit")!=head or c30.get("workflow_commit")!=head or c30.get("failed")!=0 or c30.get("result")!="PASS_C3_API_IMPORT_ADMISSION": fail("C3.0 inherited exact-head pass missing")
    if (report["c31_report_sha256"],report["c30_report_sha256"],report["callback_snapshot_sha256"])!=(digest(C31),digest(C30),digest(CALLBACK)): fail("inherited report or callback snapshot hash mismatch")
    if report["abi_probe"]["final_pe_sha256"]!=digest(PE) or side.get("final_pe_sha256")!=digest(PE): fail("ABI probe PE SHA-256 mismatch")
    if report["abi_probe"]["callsite_sidecar_sha256"]!=digest(SIDECAR): fail("callsite sidecar SHA-256 mismatch")
    abi=report["abi_probe"]
    if abi["ownership_ledger_sha256"]!=digest(LEDGER): fail("function ownership ledger SHA-256 mismatch")
    if side.get("source_commit")!=head or side.get("workflow_commit")!=head or side.get("abi_probe_only") is not True: fail("callsite sidecar source/ABI profile invalid")
    if side.get("api_invocation_enabled") is not False or side.get("api_executed") is not False: fail("compiler sidecar enabled the unwind API")
    if side.get("abi_probe_incoming_register_markers")!=["RCX=0x5555555566666666","RDX=0x1111111122222222","R8=0x7777777788888888"]: fail("compiler sidecar did not record incoming callback register markers")
    if live.get("source_commit")!=head or live.get("workflow_commit")!=head or live.get("callback_return_disposition")!="ExceptionContinueSearch": fail("live callback snapshot invalid")
    if live.get("context_argument_source")!="CALLBACK_ARGUMENT_R8" or live.get("borrowed_pointers_retained") is not False or live.get("captured_while_callback_suspended") is not True: fail("callback argument source/lifetime invalid")
    if live["callback_context_sha256_before"]!=live["callback_context_sha256_after"] or live["dispatcher_context_sha256_before"]!=live["dispatcher_context_sha256_after"]: fail("borrowed context contents changed")
    cb=report["callback"]
    if cb["exception_record_prefix_hex"].lower()!="010053e081000000" or hashlib.sha256(bytes.fromhex(cb["exception_record_prefix_hex"])).hexdigest()!=cb["exception_record_prefix_sha256"]: fail("ExceptionRecord bytes/hash invalid")
    if cb["exception_code_hex"]!="0xE0530001" or cb["exception_flags_hex"]!="0x00000081": fail("ExceptionRecord code/flags invalid")
    if cb["establisher_frame_hex"]!=cb["target_frame_hex"]: fail("TargetFrame != callback EstablisherFrame")
    if cb["context_argument_source"]!="CALLBACK_ARGUMENT_R8" or cb["callback_return_disposition"]!="ExceptionContinueSearch": fail("callback contract invalid")
    imagebase=u64(cb["image_base_hex"],"ImageBase");begin=int(cb["handler_begin_rva"],16);end=int(cb["handler_end_rva"],16);imagesize=int(cb["image_size"])
    target_ip=u64(cb["target_ip_hex"],"TargetIp")
    if imagesize<=0 or imagebase+imagesize>0xffffffffffffffff or begin<=0 or end<=begin or end>imagesize or imagebase+begin>0xffffffffffffffff or imagebase+begin!=target_ip or not(imagebase<=target_ip<imagebase+imagesize): fail("TargetIp/handler range is not checked and in-image")
    if u64(cb["target_frame_hex"],"TargetFrame")==0 or u64(cb["target_frame_hex"],"TargetFrame")!=u64(cb["establisher_frame_hex"],"EstablisherFrame"): fail("TargetFrame differs from active EstablisherFrame")
    if cb["selected_scope_index"]!=2 or cb["selected_function_symbol"]!="CatchSiblingLow" or cb["ownership_match_count"]!=1 or cb["runtime_function_match_count"]!=1 or cb["target_section_executable"] is not True: fail("C3.1 owner/candidate proof does not establish unique executable entry")
    # The two CONTEXT pointers are independently valid; equality is expressly not required.
    r8ctx=u64(cb["context_r8_pointer_hex"],"callback R8 ContextRecord")
    dcctx=u64(cb["dispatcher_context_record_pointer_hex"],"DispatcherContext.ContextRecord")
    if not r8ctx or not dcctx or r8ctx%16 or dcctx%16: fail("one borrowed CONTEXT pointer is null or misaligned")

    pe=parse_pe(PE.read_bytes());abi=report["abi_probe"]
    if abi["imported_dll"]!= "KERNEL32.dll" or abi["imported_symbols"]!=["RaiseException","RtlUnwindEx"]: fail("closed evidence import symbols mismatch")
    if int(abi["import_directory_rva"],16)!=pe["imp_rva"] or abi["import_directory_size"]!=pe["imp_size"]: fail("raw import directory does not match evidence")
    if int(abi["iat_directory_rva"],16)!=pe["iat_rva"] or abi["iat_directory_size"]!=pe["iat_size"]: fail("raw IAT directory does not match evidence")
    unwind=[entry for entry in pe["imports"] if entry[0]=="RtlUnwindEx"]
    if len(unwind)!=1: fail("raw PE RtlUnwindEx import is not unique")
    iat=unwind[0][1]
    if int(abi["rtlunwindex_iat_rva"],16)!=iat or int(side["iat_rva"])!=iat: fail("raw PE IAT RVA differs from sidecar")
    call_rva=int(abi["callsite_rva"],16);call_off=pe["rvaoff"](call_rva,6)
    call_bytes=PE.read_bytes()[call_off:call_off+6].hex()
    if call_bytes!=abi["callsite_bytes_hex"] or call_bytes[:4]!="ff15": fail("raw PE callsite bytes mismatch")
    disp=struct.unpack_from("<i",PE.read_bytes(),call_off+2)[0]
    target=call_rva+6+disp
    if target!=iat or target!=int(abi["callsite_target_rva"],16): fail("actual callsite displacement does not target the admitted IAT slot")
    prefix_bytes=bytes.fromhex(PREFIX)
    pre_rva=call_rva-len(prefix_bytes)
    if pre_rva<0: fail("callsite prefix RVA underflow")
    pre_off=pe["rvaoff"](pre_rva,len(prefix_bytes));post_off=pe["rvaoff"](call_rva+6,6)
    if PE.read_bytes()[pre_off:pre_off+len(prefix_bytes)]!=prefix_bytes or abi["callsite_prefix_hex"]!=PREFIX: fail("register/stack argument instruction sequence differs")
    if PE.read_bytes()[post_off:post_off+6].hex()!=SUFFIX or abi["callsite_suffix_hex"]!=SUFFIX: fail("post-call stack restoration sequence differs")
    if (abi["callsite_stack_allocation_bytes"],abi["caller_shadow_space_bytes"],abi["stack_argument_bytes"],abi["argument_count"])!=(48,32,16,6): fail("Windows x64 stack argument area mismatch")
    if (abi["stack_alignment_requirement_bytes"],abi["alignment_padding_bytes"])!=(16,0): fail("Windows x64 stack alignment/padding mismatch")
    # Recompute prologue-derived RSP alignment from raw .text and the ownership ledger.
    owners=[f for f in ledger.get("functions",[]) if f.get("symbol")=="PersonalityHandlerOwner"]
    if len(owners)!=1: fail("ABI owner function is not unique in function ownership ledger")
    owner=owners[0]
    start=int(owner["code_start_offset"]);end=int(owner["code_end_offset"]);pro_end=int(owner["prologue_end_offset"])
    pushed=int(owner["pushed_nonvolatile_bytes"]);sub=int(owner["sub_allocation_bytes"]);total=int(owner["total_stack_delta_bytes"])
    if start<0 or pro_end<=start or pro_end>end or end<=start: fail("ABI owner/prologue ranges invalid")
    if pushed+sub!=total or total<=0 or total%16!=8: fail("ABI owner prologue stack delta does not satisfy Win64 entry alignment")
    text_sections=[s for s in pe["sections"] if s[0]==".text"]
    if len(text_sections)!=1: fail("final PE lacks unique .text section")
    text_rva=text_sections[0][2];pro_len=pro_end-start
    pro_off=pe["rvaoff"](text_rva+start,pro_len)
    pro_sha=hashlib.sha256(PE.read_bytes()[pro_off:pro_off+pro_len]).hexdigest()
    if pro_sha!=owner["prologue_sha256"] or pro_sha!=abi["owner_prologue_sha256"]: fail("raw ABI owner prologue hash differs from ownership evidence")
    if (start,end,pro_sha,pushed,sub,total)!=(abi["owner_code_start_offset"],abi["owner_code_end_offset"],abi["owner_prologue_sha256"],abi["owner_pushed_nonvolatile_bytes"],abi["owner_sub_allocation_bytes"],abi["owner_total_stack_delta_bytes"]): fail("owner ledger and ABI evidence fields mismatch")
    call_offset=int(side["callsite_code_offset"])
    if not (start<=call_offset-72 and call_offset+12<=end): fail("ABI prefix/callsite/suffix escapes owner function")
    entry_mod=8;body_mod=(entry_mod-(total%16))%16;call_mod=(body_mod-(abi["callsite_stack_allocation_bytes"]%16))%16
    if (abi["function_entry_rsp_mod16"],abi["function_body_rsp_mod16"],abi["callsite_pre_call_rsp_mod16"])!=(8,body_mod,call_mod) or (body_mod,call_mod)!=(0,0): fail("actual owner body/call-site RSP is not 16-byte aligned")
    if side.get("function_entry_rsp_mod16")!=entry_mod or side.get("function_body_rsp_mod16")!=body_mod or side.get("callsite_pre_call_rsp_mod16")!=call_mod: fail("compiler sidecar RSP alignment fields mismatch")
    if abi["incoming_register_markers"]!=["RCX=0x5555555566666666","RDX=0x1111111122222222","R8=0x7777777788888888"]: fail("incoming callback register markers do not match the modeled PEXCEPTION_ROUTINE ABI")
    if abi["register_markers"]!=["RCX=0x1111111122222222","RDX=0x3333333344444444","R8=0x5555555566666666","R9=0x534841524E4F5531"]: fail("outgoing API register marker sidecar mismatch")
    if abi["stack_markers"]!=["[RSP+0x20]=0x7777777788888888","[RSP+0x28]=0x0000000000000000"]: fail("stack marker sidecar mismatch")
    # Verify the actual byte sequence saves the incoming callback R8 to argument 5,
    # maps inbound RCX ExceptionRecord to outgoing R8, and inbound RDX EstablisherFrame to RCX.
    transfer_ops=bytes.fromhex("4c894424204989c84889d1")
    transfer_offset=pe["rvaoff"](call_rva-38,len(transfer_ops))
    if PE.read_bytes()[transfer_offset:transfer_offset+11]!=transfer_ops: fail("callback argument shuffling into the six-argument API ABI is not proven by machine code")
    if abi["owner_export_invoked"] is not False or abi["api_invocation_enabled"] is not False or abi["api_executed"] is not False: fail("ABI marker export/API invocation not disabled")

    # Independently load the DLL and compare the relocated IAT slot to the live Kernel32 export.
    image=ctypes.WinDLL(str(PE));kernel=ctypes.WinDLL("kernel32.dll")
    try:
        base=int(image._handle);slot_addr=base+iat;slot=ctypes.c_void_p.from_address(slot_addr).value
        getproc=kernel.GetProcAddress;getproc.argtypes=[ctypes.c_void_p,ctypes.c_char_p];getproc.restype=ctypes.c_void_p
        export=getproc(ctypes.c_void_p(kernel._handle),b"RtlUnwindEx")
        if not export or slot!=export: fail("independent Windows loader IAT pointer differs from Kernel32 export")
        # PowerShell and Python are separate processes with independent ASLR
        # placements. Absolute module/slot/export addresses must therefore NOT be
        # compared across processes. Recompute the PowerShell-side arithmetic and
        # export equality internally, then independently prove this process's own
        # relocated slot equals this process's Kernel32 export.
        ps_base=u64(abi["iat_module_base_hex"],"PowerShell module base")
        ps_slot=u64(abi["iat_slot_address_hex"],"PowerShell IAT slot")
        ps_target=u64(abi["iat_target_hex"],"PowerShell IAT target")
        ps_export=u64(abi["kernel32_export_hex"],"PowerShell Kernel32 export")
        if ps_base+iat>0xffffffffffffffff or ps_base+iat!=ps_slot: fail("PowerShell live IAT slot is not module-base plus raw IAT RVA")
        if not ps_target or ps_target!=ps_export: fail("PowerShell live IAT target does not equal its Kernel32 export")
        if base+iat>0xffffffffffffffff or slot_addr!=base+iat or slot!=export: fail("independent Python-process live IAT does not equal its Kernel32 export")
    finally:
        del image;del kernel

    args=report["arguments"]
    expected={
      "target_frame":("TargetFrame","RCX",cb["target_frame_hex"]),
      "target_ip":("TargetIp","RDX",cb["target_ip_hex"]),
      "exception_record":("ExceptionRecord","R8",cb["exception_record_pointer_hex"]),
      "return_value":("ReturnValue","R9",SENTINEL),
      "context_record":("ContextRecord","[RSP+0x20]",cb["context_r8_pointer_hex"]),
      "history_table":("HistoryTable","[RSP+0x28]","0x0000000000000000"),
    }
    for key,values in expected.items():
        item=args[key]
        if (item["name"],item["location"],item["value_hex"])!=values: fail("argument provenance/mapping mismatch: "+key)
    if args["context_record"]["source"]!="current callback third argument R8": fail("ContextRecord source is not formal callback R8")
    muts=report["mutations"]
    if len(muts)<25 or report["mutation_rejections"]!=len(muts): fail("negative corpus below 25 or count mismatch")
    if len({m["name"] for m in muts})!=len(muts): fail("negative profile names duplicate")
    if any(m["rejected"] is not True or not m["reason"] for m in muts): fail("a negative profile lacks an independent rejection reason")
    if report["failed"]!=0 or report["passed"]!=report["total"] or report["passed"]!=len(report["assertions"]): fail("assertion totals inconsistent")
    for flag in ("api_invocation_enabled","api_executed","context_modified","transfer_performed","cleanup_executed","exception_object_lifecycle_enabled","production_dispatch_enabled","cpuid_executed","xgetbv_executed"):
        if report[flag] is not False: fail("disabled feature flag changed: "+flag)
    print(f"PASS C3.2.1: exact-head {head}")
    print("PASS: closed evidence schema, inherited C3.0/C3.1 proofs and SHA-256 bindings")
    print("PASS: raw AMD64 PE imports, IAT directory, callsite displacement and x64 ABI machine code")
    print("PASS: raw function prologue SHA-256 and Win64 function-body/call-site RSP alignment")
    print("PASS: Windows live IAT resolves to Kernel32!RtlUnwindEx independently")
    print("PASS: callback frame/target/ExceptionRecord/ContextRecord provenance and borrowed lifetime")
    print(f"PASS: {len(muts)} adversarial rejections; {report['passed']}/{report['total']} assertions")
    print("PASS: no RtlUnwindEx invocation, CONTEXT mutation, transfer, cleanup or production dispatch")

if __name__=="__main__":
    main()
