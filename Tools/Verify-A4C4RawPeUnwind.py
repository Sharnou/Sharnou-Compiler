#!/usr/bin/env python3
"""Independent, fail-closed AMD64 PE .pdata/.xdata decoder (R2.1).
Standard-library only. Does not consume compiler unwind manifests or encoders.
"""
from __future__ import annotations
import argparse, hashlib, json, os, struct, sys
from pathlib import Path

class DecodeError(Exception): pass
def need(ok, msg):
    if not ok: raise DecodeError(msg)
def u16(b,o): need(0 <= o <= len(b)-2, "truncated u16"); return struct.unpack_from("<H",b,o)[0]
def u32(b,o): need(0 <= o <= len(b)-4, "truncated u32"); return struct.unpack_from("<I",b,o)[0]
def digest(b): return hashlib.sha256(b).hexdigest()

def parse_pe(data: bytes):
    need(len(data)>=0x40 and data[:2]==b"MZ","invalid DOS header")
    pe=u32(data,0x3c); need(pe+24<=len(data) and data[pe:pe+4]==b"PE\0\0","invalid PE signature/header")
    machine,nsec=struct.unpack_from("<HH",data,pe+4)
    need(machine==0x8664,"PE machine is not AMD64")
    optsz=u16(data,pe+20); opt=pe+24
    need(optsz>=120 and opt+optsz<=len(data),"truncated PE32+ optional header")
    need(u16(data,opt)==0x20b,"optional header is not PE32+")
    ndd=u32(data,opt+108); need(ndd>=4 and opt+112+4*8<=opt+optsz,"exception data directory is unavailable")
    ex_rva,ex_size=struct.unpack_from("<II",data,opt+112+3*8)
    sec=opt+optsz; need(sec+nsec*40<=len(data),"truncated section table")
    headers_end=sec+nsec*40
    sections=[]; raw_ranges=[]
    for i in range(nsec):
        o=sec+i*40; name=data[o:o+8].split(b"\0",1)[0].decode("ascii","replace")
        vs,va,rs,rp=struct.unpack_from("<IIII",data,o+8)
        need(rp+rs<=len(data),"section raw range exceeds file")
        if rs:
            need(rp>=headers_end,"section raw range overlaps PE headers")
            raw_ranges.append((rp,rp+rs,name))
        extent=max(vs,rs)
        need(va+extent<=0x100000000,"section RVA extent overflows the 32-bit address space")
        if extent: sections.append({"name":name,"va":va,"vs":vs,"rs":rs,"rp":rp,"end":va+extent,"header_offset":o})
    ordered=sorted(sections,key=lambda x:x["va"])
    for a,b in zip(ordered,ordered[1:]): need(a["end"]<=b["va"],"overlapping section RVA ranges")
    raw_ordered=sorted(raw_ranges)
    for a,b in zip(raw_ordered,raw_ordered[1:]):
        need(a[1]<=b[0],"overlapping section raw file ranges (%s / %s)"%(a[2],b[2]))
    def map_rva(rva,size=1):
        need(size>0 and 0<=rva<=0xffffffff and rva+size<=0x100000000,"RVA range is empty or overflows 32-bit address space")
        hits=[s for s in sections if s["va"]<=rva and rva+size<=s["va"]+s["vs"] and rva+size<=s["va"]+s["rs"]]
        need(len(hits)==1,"RVA is unmapped, ambiguous, outside section virtual extent, or outside raw section bytes")
        s=hits[0]; off=s["rp"]+(rva-s["va"])
        need(off+size<=len(data),"RVA maps beyond file")
        return off,s
    return {"machine":machine,"sections":sections,"section_table_offset":sec,
            "exception_rva":ex_rva,"exception_size":ex_size,"map_rva":map_rva}

NONVOL={3:"RBX",5:"RBP",6:"RSI",7:"RDI",12:"R12",13:"R13",14:"R14",15:"R15"}
def decode_unwind(data, off, rva, image, section_raw_end):
    need(off+4<=section_raw_end and off+4<=len(data),"truncated UNWIND_INFO header")
    vflags,prolog,count,frame=data[off:off+4]
    version=vflags&7; flags=vflags>>3
    need(version==1,"unsupported UNWIND_INFO version")
    need(flags==0,"unsupported UNWIND_INFO flags (handlers/chaining are not admitted)")
    need(prolog>0,"zero prologue size")
    frame_reg=frame&15; frame_off=(frame>>4)*16
    need((frame_reg==0 and frame_off==0) or frame_reg in NONVOL,"invalid frame register/offset")
    cursor=off+4
    need(cursor+count*2<=section_raw_end and cursor+count*2<=len(data),"truncated UNWIND_CODE array")
    # Keep the full little-endian USHORTs. Operand slots are opaque payload
    # words; splitting their bytes into CodeOffset/UnwindOp/OpInfo loses bits.
    raw_slot_words=[struct.unpack_from("<H",data,cursor+i*2)[0] for i in range(count)]
    slots=[
        (word&0xFF,(word>>8)&0x0F,(word>>12)&0x0F,i)
        for i,word in enumerate(raw_slot_words)
    ]
    operations=[]; i=0
    while i<count:
        co,op,info,slot=slots[i]
        need(co<=prolog,"unwind code offset exceeds prologue size")
        if op==0:
            need(info in NONVOL,"UWOP_PUSH_NONVOL uses volatile/invalid register")
            operations.append({"opcode":"UWOP_PUSH_NONVOL","register":NONVOL[info],"code_offset":co,"slots":1})
            i+=1
        elif op==1:
            if info==0:
                need(i+1<count,"UWOP_ALLOC_LARGE missing 16-bit operand slot")
                raw=raw_slot_words[i+1]
                size=raw*8; used=2
                need(136<=size<=0x7FFF8,
                     "UWOP_ALLOC_LARGE OpInfo=0 size is outside its canonical 136..0x7FFF8 range")
            elif info==1:
                need(i+2<count,"UWOP_ALLOC_LARGE missing 32-bit operand slots")
                raw=raw_slot_words[i+1] | (raw_slot_words[i+2]<<16)
                size=raw; used=3
                need(0x80000<=size<=0xFFFFFFF8 and size%8==0,
                     "UWOP_ALLOC_LARGE OpInfo=1 size is outside its canonical 0x80000..0xFFFFFFF8 range")
            else: raise DecodeError("UWOP_ALLOC_LARGE has invalid OpInfo")
            need(size>0 and size%8==0,"UWOP_ALLOC_LARGE size is zero or not 8-byte aligned")
            operations.append({"opcode":"UWOP_ALLOC_LARGE","stack_bytes":size,"code_offset":co,"slots":used})
            i+=used
        elif op==2:
            size=info*8+8
            operations.append({"opcode":"UWOP_ALLOC_SMALL","stack_bytes":size,"code_offset":co,"slots":1})
            i+=1
        elif op==3:
            need(info==0 and frame_reg in NONVOL,"UWOP_SET_FPREG has invalid OpInfo/frame register")
            operations.append({"opcode":"UWOP_SET_FPREG","frame_register":NONVOL[frame_reg],"frame_offset":frame_off,"code_offset":co,"slots":1})
            i+=1
        else:
            raise DecodeError("unsupported UWOP opcode %d"%op)
    offsets=[x["code_offset"] for x in operations]
    need(offsets==sorted(offsets,reverse=True),"unwind operations are not in descending code-offset order")
    set_fpreg_count=sum(1 for x in operations if x["opcode"]=="UWOP_SET_FPREG")
    need((frame_reg==0 and set_fpreg_count==0) or (frame_reg!=0 and set_fpreg_count==1),
         "UNWIND_INFO frame register and UWOP_SET_FPREG operation disagree")
    padded=count+(count&1)
    end=off+4+padded*2
    need(end<=section_raw_end and end<=len(data),"truncated UNWIND_INFO alignment padding")
    if count&1: need(data[off+4+count*2:off+4+(count+1)*2]==b"\0\0","nonzero UNWIND_INFO padding slot")
    return {"unwind_rva":rva,"unwind_file_offset":off,"version":version,"flags":flags,
            "prologue_size":prolog,"code_slot_count":count,"frame_register":NONVOL.get(frame_reg),
            "frame_offset":frame_off,"raw_header_hex":data[off:off+4].hex(),
            "raw_codes_hex":data[off+4:off+4+count*2].hex(),
            "operations":operations,"record_size_bytes":end-off}

def decode_image(path):
    raw=Path(path).read_bytes(); pe=parse_pe(raw)
    er,es=pe["exception_rva"],pe["exception_size"]
    need((er==0 and es==0) or (er>0 and es>0),"exception directory RVA/size zero mismatch")
    need(es%12==0,"exception directory size is not a multiple of RUNTIME_FUNCTION size")
    if not es: records=[]
    else:
        pdata_off,pdata_sec=pe["map_rva"](er,es)
        need(pdata_sec["name"]==".pdata","exception directory is not in .pdata")
        records=[]; prev_end=0; unwind_ranges=[]
        for n in range(es//12):
            o=pdata_off+n*12; begin,end,unwind=struct.unpack_from("<III",raw,o)
            need(begin<end,"RUNTIME_FUNCTION has empty/reversed code range")
            need(begin>=prev_end,"RUNTIME_FUNCTION ranges overlap or are unsorted")
            code_off,code_sec=pe["map_rva"](begin,end-begin)
            need(code_sec["name"]==".text" and end<=code_sec["va"]+code_sec["vs"],"RUNTIME_FUNCTION code range is outside .text")
            prev_end=end
            need(unwind%4==0,"UNWIND_INFO RVA is not 4-byte aligned")
            uoff,usec=pe["map_rva"](unwind,4)
            need(usec["name"]==".xdata","UNWIND_INFO is not in .xdata")
            decoded=decode_unwind(raw,uoff,unwind,pe,usec["rp"]+usec["rs"])
            urange=(uoff,uoff+decoded["record_size_bytes"])
            need(all(urange[1]<=a or urange[0]>=b for a,b in unwind_ranges),"UNWIND_INFO records overlap")
            unwind_ranges.append(urange)
            records.append({"index":n,"pdata_file_offset":o,"begin_rva":begin,"end_rva":end,
                            "unwind_rva":unwind,"unwind":decoded})
    return {"schema":"sharnou.independent-pe-unwind-decode.v1","image":os.path.basename(path),
            "image_sha256":digest(raw),"image_size":len(raw),"machine":"AMD64",
            "sections":[{k:s[k] for k in ("name","va","vs","rp","rs")} for s in pe["sections"]],
            "exception_directory":{"rva":er,"size":es,"record_count":len(records)},
            "runtime_functions":records}

def self_test(path):
    raw=bytearray(Path(path).read_bytes()); pe=parse_pe(raw); er,es=pe["exception_rva"],pe["exception_size"]
    need(es>=12,"self-test requires at least one runtime function")
    p_off,_=pe["map_rva"](er,es); begin,end,urva=struct.unpack_from("<III",raw,p_off)
    u_off,_=pe["map_rva"](urva,4)
    cases=[]
    def reject(name,mutate):
        b=bytearray(raw); mutate(b)
        try:
            # Write a temporary in-memory decode using an isolated temp file.
            import tempfile
            with tempfile.NamedTemporaryFile(suffix=".exe",delete=False) as f: f.write(b); q=f.name
            try: decode_image(q)
            finally: os.unlink(q)
        except DecodeError as e: cases.append({"case":name,"rejected":True,"diagnostic":str(e)})
        else: raise DecodeError("mutation unexpectedly accepted: "+name)
    reject("wrong_machine",lambda b:struct.pack_into("<H",b,u16(b,0x3c)+4,0x14c))
    reject("truncated_exception_directory",lambda b:struct.pack_into("<I",b,u16(b,0x3c)+24+112+3*8+4,11))
    reject("unsorted_or_overlapping_pdata",lambda b:struct.pack_into("<I",b,p_off+4,begin))
    reject("unsupported_unwind_flags",lambda b:b.__setitem__(u_off,(b[u_off]&7)|0x08))
    reject("unsupported_unwind_version",lambda b:b.__setitem__(u_off,(b[u_off]&0xf8)|2))
    reject("bad_prologue_extent",lambda b:b.__setitem__(u_off+1,0))
    reject("unsupported_unwind_opcode",lambda b:b.__setitem__(u_off+5,(b[u_off+5]&0xf0)|0x0f))
    reject("truncated_alloc_large_operand",lambda b:b.__setitem__(u_off+2,2))
    reject("wrong_unwind_rva",lambda b:struct.pack_into("<I",b,p_off+8,0xffffffff))
    pdata=next(s for s in pe["sections"] if s["name"]==".pdata")
    xdata=next(s for s in pe["sections"] if s["name"]==".xdata")
    # Raw section aliasing must fail before any RVA is interpreted.
    reject("overlapping_section_raw_ranges",lambda b:struct.pack_into("<I",b,xdata["header_offset"]+20,pdata["rp"]))
    # A data directory cannot legally refer to file bytes beyond the section's loaded virtual extent.
    reject("exception_directory_outside_virtual_section",lambda b:struct.pack_into("<I",b,pdata["header_offset"]+8,es-1))
    return cases

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--image",action="append",required=True)
    ap.add_argument("--out",required=True)
    ap.add_argument("--self-test",action="store_true")
    ap.add_argument("--expected-source-sha",default="")
    a=ap.parse_args(); reports=[]; mutations=[]
    for image in a.image:
        r=decode_image(image); reports.append(r)
        if a.self_test: mutations.extend({"image":os.path.basename(image),**x} for x in self_test(image))
    result={"schema":"sharnou.r2-1-independent-pe-unwind-evidence.v1",
            "expected_source_sha":a.expected_source_sha,"images":reports,"mutation_rejections":mutations,
            "mutation_count":len(mutations)}
    Path(a.out).parent.mkdir(parents=True,exist_ok=True)
    Path(a.out).write_text(json.dumps(result,sort_keys=True,indent=2)+"\n",encoding="utf-8")
    print("R2.1 independent raw PE/.pdata/.xdata decoder: PASS; images=%d; runtime_functions=%d; mutations=%d"%(
        len(reports),sum(x["exception_directory"]["record_count"] for x in reports),len(mutations)))
if __name__=="__main__":
    try: main()
    except (DecodeError, OSError, struct.error) as e:
        print("R2.1 decoder FAIL: "+str(e),file=sys.stderr); sys.exit(2)
