#!/usr/bin/env python3
"""Independent PE, SDK DispatcherContext, SHAR_EH_DATA_V1 and selector validator for C3.1."""
from __future__ import annotations
import hashlib, json, re, struct
from pathlib import Path
from typing import Any
import jsonschema

ROOT=Path(__file__).resolve().parents[1]
BUILD=ROOT/"Build"/"NC3B"/"SEH4C31"
REPORT=BUILD/"c31-catch-scope-selection-evidence.json"
SCHEMA=ROOT/"Schemas"/"NC3B"/"NC3B4C31-CatchScopeSelection-Evidence-v1.schema.json"
DLL=BUILD/"CatchScopeSelectionOwner.dll"
C30_BUILD=ROOT/"Build"/"NC3B"/"SEH4C3"
C30_REPORT=C30_BUILD/"c3-api-import-admission-evidence.json"
C30_DLL=C30_BUILD/"CatchTransferImportOwner.dll"
C30_HEAD="db0732c287f7739007eaa447ae27bef44b52fe9f"
C2C_HEAD="2035d416bc5997175ad9a6f126fd1832d0db5dd9"
ROOT_PARENT=0xffffffff
MAGIC=0x48454853
MAX_SCOPES=4096

def fail(msg:str)->None: raise SystemExit("C3.1 evidence validation failed: "+msg)
def hbytes(b:bytes)->str: return hashlib.sha256(b).hexdigest()
def hfile(p:Path)->str:
    if not p.is_file(): fail(f"missing file: {p}")
    h=hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""): h.update(chunk)
    return h.hexdigest()
def jload(p:Path)->dict[str,Any]:
    if not p.is_file(): fail(f"missing JSON: {p}")
    try: x=json.loads(p.read_text(encoding="utf-8"))
    except Exception as e: fail(f"invalid JSON {p.name}: {e}")
    if not isinstance(x,dict): fail(f"{p.name} root is not an object")
    return x
def u16(b:bytes,o:int)->int:
    if o<0 or o+2>len(b): raise ValueError("U16 out of bounds")
    return struct.unpack_from("<H",b,o)[0]
def u32(b:bytes,o:int)->int:
    if o<0 or o+4>len(b): raise ValueError("U32 out of bounds")
    return struct.unpack_from("<I",b,o)[0]
def u64(b:bytes,o:int)->int:
    if o<0 or o+8>len(b): raise ValueError("U64 out of bounds")
    return struct.unpack_from("<Q",b,o)[0]
def rva_file(rva:int,size:int,sections:list[dict[str,int]],filelen:int)->int:
    hits=[]
    if rva<0 or size<0 or rva+size>0x100000000: raise ValueError("RVA overflow")
    for s in sections:
        if rva>=s["rva"] and rva+size<=s["rva"]+s["raw_size"]:
            at=s["raw_pointer"]+rva-s["rva"]
            if at+size>filelen: raise ValueError("raw RVA outside file")
            hits.append(at)
    if len(hits)!=1: raise ValueError("RVA not backed by exactly one raw section")
    return hits[0]
def cstr(b:bytes,o:int,n:int)->str:
    if o<0 or n<1 or o+n>len(b): raise ValueError("string range out of bounds")
    e=b.find(b"\0",o,o+n)
    if e<0: raise ValueError("unterminated import name")
    return b[o:e].decode("ascii")
def parse_pe(b:bytes)->dict[str,Any]:
    if len(b)<512 or b[:2]!=b"MZ": raise ValueError("not DOS/PE")
    p=u32(b,0x3c)
    if p<0x40 or p+24>len(b) or b[p:p+4]!=b"PE\0\0": raise ValueError("bad PE signature")
    if u16(b,p+4)!=0x8664: raise ValueError("not AMD64")
    n=u16(b,p+6); osz=u16(b,p+20); opt=p+24
    if osz<0xf0 or opt+osz>len(b) or u16(b,opt)!=0x20b: raise ValueError("not complete PE32+")
    image=u32(b,opt+56); st=opt+osz
    if n<1 or n>96 or st+n*40>len(b): raise ValueError("invalid section table")
    names=[]; sections=[]
    for i in range(n):
        at=st+i*40
        name=b[at:at+8].split(b"\0",1)[0].decode("ascii")
        s={"index":i,"name":name,"rva":u32(b,at+12),"vsize":u32(b,at+8),
           "raw_size":u32(b,at+16),"raw_pointer":u32(b,at+20),"flags":u32(b,at+36)}
        if not s["vsize"] or s["rva"]+s["vsize"]>image or s["raw_pointer"]+s["raw_size"]>len(b): raise ValueError(f"bad {name} extent")
        names.append(name); sections.append(s)
    def one(name:str)->dict[str,int]:
        rows=[s for s in sections if s["name"]==name]
        if len(rows)!=1: raise ValueError(f"must have exactly one {name}")
        return rows[0]
    text,idata,pdata,xdata=(one(x) for x in (".text",".idata",".pdata",".xdata"))
    if text["flags"]&0xE0000000!=0x60000000: raise ValueError(".text permissions invalid")
    if idata["flags"]!=0xC0000040 or (idata["vsize"],idata["raw_size"])!=(0x200,0x200): raise ValueError(".idata permissions/size invalid")
    for s in (pdata,xdata):
        if not s["flags"]&0x40000000 or s["flags"]&0xA0000000: raise ValueError(f"{s['name']} must be read-only/non-executable")
    ir,isize=struct.unpack_from("<II",b,opt+120); ar,asz=struct.unpack_from("<II",b,opt+208)
    if (ir,isize)!=(idata["rva"],0x28) or (ar,asz)!=(idata["rva"]+0xa0,0x18): raise ValueError("Import/IAT directory extents invalid")
    io=rva_file(ir,40,sections,len(b))
    oft,ts,fw,nr,ft=struct.unpack_from("<IIIII",b,io)
    if (oft,ts,fw,nr,ft)!=(idata["rva"]+0xc0,0,0,idata["rva"]+0x40,idata["rva"]+0xa0): raise ValueError("import descriptor mismatch")
    if b[io+20:io+40]!=bytes(20): raise ValueError("null descriptor not zero")
    dn=rva_file(nr,13,sections,len(b))
    if cstr(b,dn,13)!="KERNEL32.dll": raise ValueError("wrong DLL import")
    ilto=rva_file(oft,24,sections,len(b)); iato=rva_file(ft,24,sections,len(b))
    expected=(idata["rva"]+0x60,idata["rva"]+0x78,0)
    if tuple(u64(b,ilto+8*i) for i in range(3))!=expected or tuple(u64(b,iato+8*i) for i in range(3))!=expected: raise ValueError("ILT/IAT mismatch")
    h1=rva_file(expected[0],17,sections,len(b)); h2=rva_file(expected[1],14,sections,len(b))
    if u16(b,h1) or u16(b,h2) or [cstr(b,h1+2,15),cstr(b,h2+2,12)]!=["RaiseException","RtlUnwindEx"]: raise ValueError("wrong import-by-name records")
    er,es=struct.unpack_from("<II",b,opt+136)
    if er!=pdata["rva"] or es<12 or es%12: raise ValueError("Exception Directory invalid")
    po=rva_file(er,es,sections,len(b)); rows=[]; prev=0
    for i in range(es//12):
        begin,end,unwind=struct.unpack_from("<III",b,po+i*12)
        if begin>=end or i and begin<prev: raise ValueError(".pdata order/overlap invalid")
        if unwind&3 or unwind<xdata["rva"] or unwind+4>xdata["rva"]+xdata["vsize"]: raise ValueError(".pdata xdata reference invalid")
        rows.append({"index":i,"begin":begin,"end":end,"unwind":unwind,"raw_offset":po+i*12}); prev=end
    return {"image_size":image,"sections":sections,"text":text,"idata":idata,"pdata":pdata,"xdata":xdata,
            "raise_iat_rva":idata["rva"]+0xa0,"unwind_iat_rva":idata["rva"]+0xa8,
            "imports":["RaiseException","RtlUnwindEx"],"runtime":rows}
def parse_dispatcher(path:Path)->dict[str,Any]:
    text=path.read_text(encoding="utf-8",errors="strict")
    pat=r"(?is)typedef\s+struct\s+_DISPATCHER_CONTEXT\s*\{(.*?)\}\s*DISPATCHER_CONTEXT\s*,\s*\*PDISPATCHER_CONTEXT\s*;"
    matches=list(re.finditer(pat,text))
    if len(matches)!=1: raise ValueError(f"SDK DISPATCHER_CONTEXT definitions={len(matches)}, expected exactly one")
    body=re.sub(r"(?s)/\*.*?\*/|//[^\r\n]*"," ",matches[0].group(1))
    fields=[]
    for item in body.split(";"):
        item=re.sub(r"\s+"," ",item).strip()
        if not item: continue
        m=re.fullmatch(r"([A-Za-z_][A-Za-z0-9_ ]*\*?)\s+([A-Za-z_]\w*)",item)
        if not m: raise ValueError(f"unrecognized SDK field {item!r}")
        fields.append((m.group(1).strip(),m.group(2)))
    expected=[("ULONG64","ControlPc"),("ULONG64","ImageBase"),("PRUNTIME_FUNCTION","FunctionEntry"),
        ("ULONG64","EstablisherFrame"),("ULONG64","TargetIp"),("PCONTEXT","ContextRecord"),
        ("PEXCEPTION_ROUTINE","LanguageHandler"),("PVOID","HandlerData"),
        ("PUNWIND_HISTORY_TABLE","HistoryTable"),("ULONG","ScopeIndex"),("ULONG","Fill0")]
    if fields!=expected: raise ValueError(f"SDK DispatcherContext field sequence differs: {fields!r}")
    sizes={t:(8 if t!="ULONG" else 4) for t,_ in fields}; offsets={}; cursor=0
    for typ,name in fields:
        size=sizes[typ]; align=min(size,8); cursor=(cursor+align-1)&~(align-1); offsets[name]=cursor; cursor+=size
    total=(cursor+7)&~7
    if total!=80: raise ValueError(f"SDK DispatcherContext size {total} != 80")
    return {"fields":[{"type":t,"name":n} for t,n in fields],"offsets":offsets,"size":total,"sha256":hfile(path)}
def parse_handler(data:bytes, *, pc:int, owner_begin:int, owner_end:int, image_size:int,
                  text_begin:int,text_end:int,owners:dict[tuple[int,int],tuple[str,str]],frame:int)->dict[str,Any]:
    if not isinstance(data,bytes) or len(data)<32 or len(data)>1048576: raise ValueError("HandlerData extent invalid")
    magic=u32(data,0); version=u16(data,4); hs=u16(data,6); total=u32(data,8); count=u32(data,12); es=u16(data,16); flags=u16(data,18)
    fb=u32(data,20); fe=u32(data,24); reserved=u32(data,28)
    if (magic,version,hs,es,flags,reserved)!=(0x48454853,1,32,32,0,0): raise ValueError("SHAR header contract invalid")
    if count>MAX_SCOPES or total!=32+count*32 or len(data)!=total: raise ValueError("SHAR total/count/extent invalid")
    if (fb,fe)!=(owner_begin,owner_end) or not (0<owner_begin<owner_end<=image_size): raise ValueError("SHAR owner range invalid")
    if not owner_begin<=pc<owner_end: raise ValueError("ControlPc outside active owner function")
    if frame<=0 or frame>=1<<64: raise ValueError("EstablisherFrame invalid")
    scopes=[]; sibling=set()
    for i in range(count):
        at=32+i*32
        pb,pe,hb,he,filter_rva,parent=struct.unpack_from("<IIIIII",data,at)
        kind,ef,depth,order=struct.unpack_from("<HHHH",data,at+24)
        if not owner_begin<=pb<pe<=owner_end: raise ValueError(f"scope {i} protected range invalid")
        if not 0<hb<he<=image_size or not text_begin<=hb<he<=text_end: raise ValueError(f"scope {i} handler range not executable .text")
        owner=owners.get((hb,he))
        if owner is None: raise ValueError(f"scope {i} handler does not exactly match one owner function")
        if filter_rva: raise ValueError(f"scope {i} filter is unsupported")
        if ef: raise ValueError(f"scope {i} reserved flags nonzero")
        if kind not in (1,2): raise ValueError(f"scope {i} kind invalid")
        if parent==ROOT_PARENT:
            if depth: raise ValueError(f"root scope {i} depth nonzero")
        else:
            if parent>=i: raise ValueError(f"scope {i} parent not earlier")
            p=scopes[parent]
            if not (p["pb"]<=pb and p["pe"]>=pe and (p["pb"]<pb or p["pe"]>pe)): raise ValueError(f"scope {i} parent containment invalid")
            if depth!=p["depth"]+1: raise ValueError(f"scope {i} depth mismatch")
        key=(parent,order)
        if key in sibling: raise ValueError(f"scope {i} duplicate sibling order")
        sibling.add(key)
        scopes.append({"index":i,"pb":pb,"pe":pe,"hb":hb,"he":he,"parent":parent,"kind":kind,"depth":depth,"order":order,"symbol":owner[0],"function_id":owner[1]})
    eligible=[s for s in scopes if s["kind"]==1 and s["pb"]<=pc<s["pe"]]
    if not eligible: return {"selected":False,"scope_index":None,"frame":frame,"reason":"NO_ELIGIBLE_LOCAL_CATCH"}
    deepest=max(s["depth"] for s in eligible); tier=[s for s in eligible if s["depth"]==deepest]
    order=min(s["order"] for s in tier); finalists=[s for s in tier if s["order"]==order]
    if len(finalists)!=1: raise ValueError("ambiguous eligible scopes after lexical depth/Order")
    s=finalists[0]
    return {"selected":True,"scope_index":s["index"],"symbol":s["symbol"],"function_id":s["function_id"],
            "begin":s["hb"],"end":s["he"],"frame":frame,"depth":s["depth"],"order":s["order"],
            "target_ip_rva":s["hb"],"reason":"MAX_DEPTH_THEN_MIN_SIBLING_ORDER"}
def pack_data(scopes:list[dict[str,int]],ob:int=0x1100,oe:int=0x1200)->bytes:
    b=bytearray(32+32*len(scopes)); struct.pack_into("<IHHIIHHIII",b,0,MAGIC,1,32,len(b),len(scopes),32,0,ob,oe,0)
    for i,s in enumerate(scopes):
        at=32+i*32; struct.pack_into("<IIIIIIHHHH",b,at,s["pb"],s["pe"],s["hb"],s["he"],s.get("filter",0),s.get("parent",ROOT_PARENT),s.get("kind",1),s.get("flags",0),s.get("depth",0),s.get("order",i))
    return bytes(b)
def mutation_tests()->tuple[list[str],dict[str,Any]]:
    owners={(0x2100,0x2120):("Root","fn:root"),(0x2200,0x2220):("High","fn:high"),
        (0x2300,0x2320):("Low","fn:low"),(0x2400,0x2420):("Cleanup","fn:cleanup"),(0x2500,0x2520):("Deep","fn:deep")}
    scopes=[{"pb":0x1100,"pe":0x1200,"hb":0x2100,"he":0x2120,"parent":ROOT_PARENT,"kind":1,"depth":0,"order":0},
      {"pb":0x1110,"pe":0x11f0,"hb":0x2200,"he":0x2220,"parent":0,"kind":1,"depth":1,"order":7},
      {"pb":0x1110,"pe":0x11f0,"hb":0x2300,"he":0x2320,"parent":0,"kind":1,"depth":1,"order":2},
      {"pb":0x1100,"pe":0x1200,"hb":0x2400,"he":0x2420,"parent":ROOT_PARENT,"kind":2,"depth":0,"order":1}]
    good=pack_data(scopes)
    def check(b:bytes,pc:int=0x1150)->dict[str,Any]:
        return parse_handler(b,pc=pc,owner_begin=0x1100,owner_end=0x1200,image_size=0x5000,
            text_begin=0x1000,text_end=0x3000,owners=owners,frame=0x1f000)
    result=check(good)
    if not result["selected"] or result["scope_index"]!=2 or result["order"]!=2:
        raise ValueError("same-parent overlapping sibling Order precedence failed")
    if check(good,0x1110)["scope_index"]!=2: raise ValueError("ProtectedBegin must be inclusive")
    if check(good,0x11f0)["scope_index"]!=0: raise ValueError("ProtectedEnd must be exclusive")
    nested=scopes+[{"pb":0x1120,"pe":0x11e0,"hb":0x2500,"he":0x2520,"parent":2,"kind":1,"depth":2,"order":4}]
    if check(pack_data(nested))["scope_index"]!=4: raise ValueError("greatest lexical depth must win")
    cleanup=pack_data([{"pb":0x1100,"pe":0x1200,"hb":0x2400,"he":0x2420,"parent":ROOT_PARENT,"kind":2,"depth":0,"order":0}])
    if check(cleanup)["selected"]: raise ValueError("cleanup must never be selected")
    no_match=pack_data([{"pb":0x1100,"pe":0x1140,"hb":0x2100,"he":0x2120,"parent":ROOT_PARENT,"kind":1,"depth":0,"order":0}])
    if check(no_match)["selected"]: raise ValueError("no-match profile must produce no candidate")

    base=bytearray(good)
    mutants:list[tuple[str,bytes]]=[]
    def setv(name:str,offset:int,fmt:str,value:int)->None:
        b=bytearray(base);struct.pack_into(fmt,b,offset,value);mutants.append((name,bytes(b)))
    setv("magic",0,"<I",0)
    setv("version",4,"<H",2)
    setv("header size",6,"<H",31)
    setv("total size",8,"<I",len(good)-1)
    setv("scope count",12,"<I",MAX_SCOPES+1)
    setv("entry size",16,"<H",16)
    setv("header flags",18,"<H",1)
    setv("owner begin",20,"<I",0x10ff)
    setv("owner end",24,"<I",0x1201)
    setv("reserved",28,"<I",1)
    setv("empty interval",32,"<I",0x1200)
    setv("interval outside owner",36,"<I",0x1201)
    setv("handler outside text",40,"<I",0x3000)
    setv("handler reversed",44,"<I",0x20ff)
    setv("unsupported filter",48,"<I",0x2101)
    setv("forward parent",52,"<I",4)
    setv("invalid kind",56,"<H",3)
    setv("entry flags",58,"<H",1)
    setv("root depth",60,"<H",1)
    setv("duplicate sibling order",32+2*32+30,"<H",7)
    setv("wrong lexical depth",32+32+28,"<H",3)
    b=bytearray(base)
    struct.pack_into("<II",b,32+32,0x1100,0x1200)
    mutants.append(("parent interval equality",bytes(b)))
    b=bytearray(base)
    struct.pack_into("<II",b,32+8,0x2150,0x2160)
    mutants.append(("handler ownership mismatch",bytes(b)))
    setv("begin before owner",32+32,"<I",0x10ff)
    mutants.extend([("truncated",good[:-1]),("trailing",good+b"\0")])
    rejected=[]
    for name,b in mutants:
        try: check(b)
        except ValueError: rejected.append(name)
        else: raise ValueError(f"malformed selector profile accepted: {name}")
    if len(rejected)<20: raise ValueError(f"only {len(rejected)} malformed profiles rejected")
    return rejected,result
def main()->None:
    ev=jload(REPORT); schema=jload(SCHEMA)
    try: jsonschema.Draft202012Validator.check_schema(schema); jsonschema.validate(ev,schema)
    except jsonschema.ValidationError as e: fail("schema: "+e.message)
    except jsonschema.SchemaError as e: fail("invalid schema: "+e.message)
    head=ev["source_commit"]
    if ev["workflow_commit"]!=head or ev["qualified_c3_0_base"]!=C30_HEAD or ev["qualified_c2c_base"]!=C2C_HEAD: fail("head ancestry binding mismatch")
    if hfile(DLL)!=ev["final_pe_sha256"]: fail("final PE SHA mismatch")
    c30=jload(C30_REPORT)
    if c30.get("source_commit")!=head or c30.get("workflow_commit")!=head or c30.get("result")!="PASS_C3_API_IMPORT_ADMISSION": fail("current-head C3.0 predecessor is not PASS")
    if hfile(C30_REPORT)!=ev["c3_0_evidence_sha256"] or hfile(C30_DLL)!=ev["c3_0_final_pe_sha256"]: fail("C3.0 predecessor evidence hash mismatch")
    pebytes=DLL.read_bytes(); pe=parse_pe(pebytes)
    if pe["imports"]!=["RaiseException","RtlUnwindEx"] or ev["imported_dll"]!="KERNEL32.dll" or ev["imported_symbols"]!=pe["imports"]: fail("C3.1 final PE import profile differs")
    if pe["raise_iat_rva"]!=int(ev["raiseexception_iat_rva"],16) or pe["unwind_iat_rva"]!=int(ev["rtlunwindex_iat_rva"],16): fail("C3.1 import RVAs mismatch")
    if not ev["raw_import_layout_verified"] or not ev["live_iat_resolution_verified"]: fail("live C3.1 import/IAT load proof missing")
    sdk=parse_dispatcher(Path(ev["dispatcher_header_path"]))
    if sdk["sha256"]!=ev["dispatcher_header_sha256"] or sdk["fields"]!=ev["dispatcher_fields"] or sdk["offsets"]!=ev["dispatcher_field_offsets"] or sdk["size"]!=ev["dispatcher_context_size"]: fail("SDK DispatcherContext header/layout evidence mismatch")
    sec=pe["sections"]; tx=pe["text"]; xd=pe["xdata"]
    owners={}
    for item in ev["owned_functions"]:
        pair=(int(item["begin_rva"],16),int(item["end_rva"],16))
        if pair in owners: fail("duplicate function code ownership range")
        owners[pair]=(item["symbol"],item["function_id"])
    ob=int(ev["owner_function_begin_rva"],16); oe=int(ev["owner_function_end_rva"],16)
    matches=[r for r in pe["runtime"] if (r["begin"],r["end"])==(ob,oe)]
    if len(matches)!=1: fail("owner RUNTIME_FUNCTION not unique")
    rf=matches[0]
    if rf["index"]!=ev["runtime_function_index"]: fail("owner .pdata index mismatch")
    uoff=rva_file(rf["unwind"],4,sec,len(pebytes)); uh=pebytes[uoff]
    if (uh&7)!=1 or (uh>>3)!=1: fail("owner UNWIND_INFO is not v1 EHANDLER")
    handler_offset=4+2*(pebytes[uoff+2]+(pebytes[uoff+2]&1))
    handler_rva=u32(pebytes,uoff+handler_offset)
    data_rva=rf["unwind"]+handler_offset+4
    data_off=rva_file(data_rva,32,sec,len(pebytes)); data_size=u32(pebytes,data_off+8)
    raw=pebytes[data_off:data_off+data_size]
    if len(raw)!=data_size or hbytes(raw)!=ev["handler_data_sha256"]: fail("HandlerData raw bytes/hash mismatch")
    if data_rva!=int(ev["handler_data_rva"],16) or data_size!=ev["handler_data_size"]: fail("HandlerData RVA/size mismatch")
    if data_rva<xd["rva"] or data_rva+data_size>xd["rva"]+xd["vsize"] or xd["flags"]&0xA0000000: fail("HandlerData is not fully read-only/non-executable .xdata")
    base=int(ev["loaded_image_base_hex"],16); pc=int(ev["control_pc_hex"],16); pc_rva=pc-base
    if pc_rva!=int(ev["control_pc_rva"],16): fail("ControlPc RVA arithmetic mismatch")
    if int(ev["dispatcher_image_base_hex"],16)!=base or int(ev["dispatcher_control_pc_hex"],16)!=pc: fail("DispatcherContext base/ControlPc mismatch")
    if int(ev["dispatcher_establisher_frame_hex"],16)!=int(ev["callback_establisher_frame_hex"],16): fail("EstablisherFrame does not match RDX")
    if int(ev["dispatcher_context_record_hex"],16)!=int(ev["callback_context_record_hex"],16): fail("ContextRecord does not match R8")
    if int(ev["dispatcher_handler_data_hex"],16)!=base+data_rva: fail("DispatcherContext.HandlerData pointer mismatch")
    if int(ev["dispatcher_language_handler_hex"],16)!=base+handler_rva: fail("DispatcherContext.LanguageHandler pointer mismatch")
    expected_fe=base+pe["pdata"]["rva"]+rf["index"]*12
    if int(ev["dispatcher_function_entry_hex"],16)!=expected_fe: fail("DispatcherContext.FunctionEntry pointer mismatch")
    if not ev["callback_context_record_unchanged"] or ev["callback_context_record_sha256_before"]!=ev["callback_context_record_sha256_after"]: fail("callback ContextRecord was modified")
    selector=parse_handler(raw,pc=pc_rva,owner_begin=ob,owner_end=oe,image_size=pe["image_size"],text_begin=tx["rva"],
       text_end=tx["rva"]+tx["vsize"],owners=owners,frame=int(ev["callback_establisher_frame_hex"],16))
    if not selector["selected"]: fail("actual active callback ControlPc selected no catch")
    checks=[("scope index","scope_index","selected_scope_index"),("symbol","symbol","selected_function_symbol"),("function ID","function_id","selected_function_id")]
    for label,key,field in checks:
        if selector[key]!=ev[field]: fail(f"selected {label} differs from independent parse")
    if selector["begin"]!=int(ev["selected_handler_begin_rva"],16) or selector["end"]!=int(ev["selected_handler_end_rva"],16): fail("selected handler extent mismatch")
    if selector["frame"]!=int(ev["target_frame_candidate_hex"],16) or selector["frame"]!=int(ev["callback_establisher_frame_hex"],16): fail("TargetFrame candidate is not the callback's EstablisherFrame")
    if selector["target_ip_rva"]!=int(ev["target_ip_candidate_rva"],16) or base+selector["target_ip_rva"]!=int(ev["target_ip_candidate_hex"],16): fail("diagnostic catch-entry address arithmetic mismatch")
    if int(ev["callback_return_eax"],16)!=1 or ev["callback_return_disposition"]!="ExceptionContinueSearch": fail("callback did not return ContinueSearch")
    if ev["api_invocation_enabled"] or ev["api_executed"] or ev["context_modified"] or ev["transfer_performed"] or ev["catch_code_executed"] or ev["cleanup_executed"] or ev["exception_object_lifecycle_enabled"] or ev["cpuid_executed"] or ev["xgetbv_executed"]: fail("C3.1 crossed its no-transfer/no-cleanup boundary")
    rejected,result=mutation_tests()
    if len(rejected)!=ev["selector_mutation_rejections"] or len(rejected)<20 or len(rejected)!=len(ev["selector_mutation_cases"]): fail("independent selector mutation corpus count mismatch")
    if ev["selector_mutation_cases"]!=rejected: fail("selector mutation labels differ from independent adversarial corpus")
    print(f"C3.1 PASS: image={ev['final_pe_sha256']} scope={selector['scope_index']} target={selector['symbol']} rejected={rejected}; transfer/API/CONTEXT/cleanup/object lifecycle/CPUID/XGETBV disabled")
if __name__=="__main__": main()
