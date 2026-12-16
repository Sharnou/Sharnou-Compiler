#!/usr/bin/env python3
"""Tamper tests for ledger non-trust and raw PE frame mismatch rejection."""
import argparse,json,struct,subprocess,sys
from pathlib import Path

def require(ok,msg):
    if not ok: raise AssertionError(msg)

def run(verifier,source,pe,metadata,scratch,temp):
    return subprocess.run([sys.executable,str(verifier),"--source",str(source),"--pe",str(pe),
      "--metadata",str(metadata),"--scratch-contract",str(scratch),"--temp-contract",str(temp)],
      stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,check=False)

def main():
    ap=argparse.ArgumentParser()
    for n in ("source","pe","metadata","scratch-contract","temp-contract","verifier","output-dir"):
        ap.add_argument("--"+n,required=True)
    a=ap.parse_args()
    source,pe,meta,sc,tc,verifier,out=map(Path,(a.source,a.pe,a.metadata,a.scratch_contract,a.temp_contract,a.verifier,a.output_dir))
    out.mkdir(parents=True,exist_ok=True)
    baseline=run(verifier,source,pe,meta,sc,tc)
    require(baseline.returncode==0,"baseline verifier failed:\n"+baseline.stdout)

    ledger=json.loads(meta.read_text(encoding="utf-8-sig"))
    for row in ledger["functions"]:
        row["slot_count"]=999999;row["temp_slots"]=999999;row["temp_high_water_slots"]=999999
        row["scratch_position"]=0xDEADBEEF;row["scratch_demand_bytes"]=0xDEADBEEF
        row["scratch_aligned_demand_bytes"]=0xDEADBEEF;row["required_local_bytes"]=1
        row["sub_allocation_bytes"]=1;row["total_stack_delta_bytes"]=1
        row["scratch_plan"]={"forged":True,"plan_sha256":"0"*64}
    forged=out/"forged-sizing-metadata.json"
    forged.write_text(json.dumps(ledger,indent=2)+"\n",encoding="utf-8")
    replay=run(verifier,source,pe,forged,sc,tc)
    require(replay.returncode==0,"forged sizing metadata influenced independent verifier:\n"+replay.stdout)

    data=bytearray(pe.read_bytes())
    peoff=struct.unpack_from("<I",data,0x3C)[0]
    nsec=struct.unpack_from("<H",data,peoff+6)[0]
    optsize=struct.unpack_from("<H",data,peoff+20)[0]
    opt=peoff+24
    headers=struct.unpack_from("<I",data,opt+60)[0]
    exc_rva,exc_size=struct.unpack_from("<II",data,opt+112+24)
    sec={}
    table=opt+optsize
    for i in range(nsec):
        o=table+i*40;name=data[o:o+8].split(b"\0")[0].decode("ascii")
        vs,va,rs,rp=struct.unpack_from("<IIII",data,o+8);sec[name]=(va,vs,rp,rs)
    def rva_off(rva,size=1):
        if rva<headers:return rva
        for va,vs,rp,rs in sec.values():
            if va<=rva and rva+size<=va+max(vs,rs):return rp+rva-va
        raise AssertionError("test RVA unmapped: "+hex(rva))
    pdata_off=rva_off(exc_rva,exc_size)
    text_rva=sec[".text"][0]
    first=ledger["functions"][0]
    begin=text_rva+int(first["code_start_offset"])
    runtime=[]
    for i in range(0,exc_size,12):runtime.append(struct.unpack_from("<III",data,pdata_off+i))
    matches=[x for x in runtime if x[0]==begin]
    require(len(matches)==1,"cannot locate target .pdata row")
    _,_,unwind_rva=matches[0]
    unwind_off=rva_off(unwind_rva,4)
    prologue_size=data[unwind_off+1]
    text_off=rva_off(begin,prologue_size)
    pro=data[text_off:text_off+prologue_size]
    sub=None
    for i in range(len(pro)):
        if pro[i:i+3]==b"\x48\x81\xEC" and i+7<=len(pro):sub=(i,4);break
        if pro[i:i+3]==b"\x48\x83\xEC" and i+4<=len(pro):sub=(i,1);break
    require(sub is not None,"SUB RSP not found in target prologue")
    subrel,width=sub
    text_bad=bytearray(data);field=text_off+subrel+3
    if width==4:
        old=struct.unpack_from("<I",text_bad,field)[0];struct.pack_into("<I",text_bad,field,old+8)
    else:
        old=struct.unpack_from("<b",text_bad,field)[0];require(old<119,"short SUB RSP immediate cannot be increased safely");struct.pack_into("<b",text_bad,field,old+8)
    text_path=out/"tampered-text-sub-rsp.exe";text_path.write_bytes(text_bad)
    bad_text=run(verifier,source,text_path,forged,sc,tc)
    require(bad_text.returncode!=0,"raw .text SUB RSP mutation was not rejected")

    # Decode raw 16-bit slots to find the actual allocation operand, including
    # the full-width UWOP_ALLOC_LARGE payload word used by the R2.1 foundation.
    version,prologue_size,code_count,frame=struct.unpack_from("<BBBB",data,unwind_off)
    words=[struct.unpack_from("<H",data,unwind_off+4+i*2)[0] for i in range(code_count)]
    i=0;alloc_field=None
    while i<code_count:
        primary=i;word=words[i];op=(word>>8)&0xF;info=(word>>12)&0xF;i+=1
        if op==1 and info==0:
            require(i<code_count,"truncated ALLOC_LARGE payload")
            alloc_field=unwind_off+4+i*2;break
        if op==1 and info==1:
            require(i+1<code_count,"truncated ALLOC_LARGE far payload")
            alloc_field=unwind_off+4+i*2;break
        if op==2:
            alloc_field=unwind_off+4+primary*2;break
        if op in (4,8):i+=1
        elif op in (5,9):i+=2
    require(alloc_field is not None,"allocation field not found in .xdata")
    xdata_bad=bytearray(data);raw=struct.unpack_from("<H",xdata_bad,alloc_field)[0]
    if op==2:
        info=(raw>>12)&0xF;require(info<15,"cannot increment small-allocation OpInfo")
        raw=(raw&0x0FFF)|((info+1)<<12)
    elif op==1 and info==1:raw=(raw+8)&0xFFFF
    else:raw=(raw+1)&0xFFFF
    struct.pack_into("<H",xdata_bad,alloc_field,raw)
    xdata_path=out/"tampered-xdata-unwind.exe";xdata_path.write_bytes(xdata_bad)
    bad_xdata=run(verifier,source,xdata_path,forged,sc,tc)
    require(bad_xdata.returncode!=0,"raw .xdata allocation mutation was not rejected")

    report={"schema":"sharnou.compiler.ast-to-pe-frame-adversarial-tests.v1",
      "ledger_sizing_fields_mutated":True,"ledger_tamper_does_not_change_verifier_result":True,
      "raw_text_sub_rsp_mutation_rejected":True,"raw_xdata_unwind_allocation_mutation_rejected":True,
      "tests_passed":4,"tests_failed":0}
    (out/"ast-to-pe-adversarial-report.json").write_text(json.dumps(report,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(report,sort_keys=True,separators=(",",":")))
    print("PASS_A4_C4_AST_TO_PE_TAMPER tests=4")
    return 0

if __name__=="__main__":
    try:raise SystemExit(main())
    except Exception as exc:
        print("FAIL_A4_C4_AST_TO_PE_TAMPER: "+str(exc),file=sys.stderr)
        raise SystemExit(2)
