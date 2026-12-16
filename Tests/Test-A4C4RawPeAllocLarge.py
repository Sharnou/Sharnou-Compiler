#!/usr/bin/env python3
"""Raw UNWIND_INFO UWOP_ALLOC_LARGE range and high-bit regression tests (R2.1)."""
from __future__ import annotations
import argparse
import importlib.util
import json
import struct
import sys
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]


def load_decoder():
    path=ROOT/"Tools"/"Verify-A4C4RawPeUnwind.py"
    spec=importlib.util.spec_from_file_location("sharnou_r2_1_pe_unwind",path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load R2.1 independent PE unwind decoder")
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def make_record(op_info, allocation=None, truncated=False):
    # Primary UNWIND_CODE word: CodeOffset[7:0], UnwindOp[11:8], OpInfo[15:12].
    # All subsequent operand slots are plain little-endian USHORT values.
    words=[7|(((op_info<<4)|1)<<8)]
    if op_info==0 and not truncated:
        assert allocation is not None and allocation%8==0
        words.append(allocation//8)
    elif op_info==1:
        assert allocation is not None
        words.extend((allocation&0xFFFF,(allocation>>16)&0xFFFF))
    elif op_info not in (0,1):
        words.append(0)
    count=len(words)
    data=bytearray((1,7,count,0))
    for word in words:
        data.extend(struct.pack("<H",word))
    if count&1:
        data.extend(b"\0\0")
    return bytes(data)


POSITIVE=[
    ("opinfo0_minimum_0x88",0,0x88),
    ("opinfo0_high_bits_0x78000",0,0x78000),
    ("opinfo0_maximum_0x7fff8",0,0x7FFF8),
    ("opinfo1_minimum_0x80000",1,0x80000),
    ("opinfo1_high_bits_0xf1000",1,0xF1000),
    ("opinfo1_0xffff8",1,0xFFFF8),
    ("opinfo1_0x100000",1,0x100000),
]
NEGATIVE=[
    ("opinfo0_below_large_minimum_0x80",0,0x80,False),
    ("opinfo1_noncanonical_0x7fff0",1,0x7FFF0,False),
    ("opinfo1_noncanonical_opinfo0_max_0x7fff8",1,0x7FFF8,False),
    ("opinfo1_unaligned_0x80001",1,0x80001,False),
    ("opinfo1_unaligned_uint32_max_0xfffffff9",1,0xFFFFFFF9,False),
    ("invalid_opinfo_2",2,0x100000,False),
    ("truncated_opinfo0_operand",0,None,True),
]


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--out",required=True)
    args=parser.parse_args()
    decoder=load_decoder()
    cases=[]
    for name,op_info,allocation in POSITIVE:
        decoded=decoder.decode_unwind(make_record(op_info,allocation),0,0x1000,None,
                                      len(make_record(op_info,allocation)))
        operations=[x for x in decoded["operations"] if x["opcode"]=="UWOP_ALLOC_LARGE"]
        if len(operations)!=1 or operations[0]["stack_bytes"]!=allocation:
            raise AssertionError(f"{name}: expected {allocation:#x}, got {operations}")
        cases.append({"case":name,"expected_stack_bytes":allocation,
                      "decoded_stack_bytes":operations[0]["stack_bytes"],"accepted":True})
    for name,op_info,allocation,truncated in NEGATIVE:
        raw=make_record(op_info,allocation,truncated)
        try:
            decoder.decode_unwind(raw,0,0x1000,None,len(raw))
        except decoder.DecodeError as error:
            cases.append({"case":name,"rejected":True,"diagnostic":str(error)})
        else:
            raise AssertionError("malformed/noncanonical encoding unexpectedly accepted: "+name)
    report={"schema":"sharnou.r2-1-alloc-large-regression.v1",
            "positive_case_count":len(POSITIVE),"negative_case_count":len(NEGATIVE),
            "cases":cases}
    out=Path(args.out)
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(report,sort_keys=True,indent=2)+"\n",encoding="utf-8")
    print(f"R2.1 UWOP_ALLOC_LARGE: PASS; positive={len(POSITIVE)}; negative={len(NEGATIVE)}")
    return 0


if __name__=="__main__":
    try:
        raise SystemExit(main())
    except (AssertionError,OSError,ValueError,KeyError,TypeError) as error:
        print("R2.1 alloc-large regression FAIL: "+str(error),file=sys.stderr)
        raise SystemExit(2)
