#!/usr/bin/env python3
"""Independent source-AST -> AMD64 PE frame verifier. Standard library only."""
import argparse, hashlib, json, re, struct, sys
from pathlib import Path
MAX_FRAME=0x100000
INT32_MIN=-(1<<31)
INT32_MAX=(1<<31)-1
def req(ok,msg):
    if not ok: raise ValueError(msg)
def au(n,a): return (n+a-1)&~(a-1)
def constant_value(node):
    """Mirror Stage0 Get-ConstantValue for the integer AST subset."""
    kind=node["k"]
    if kind=="Int":
        return ("Integer",int(node["n"]))
    if kind=="Str":
        return ("String",node["v"])
    if kind in ("Var","Call","Null"):
        return None
    if kind=="Unary":
        child=constant_value(node["x"])
        if child is None:
            return None
        number=int(child[1])
        if node["op"]=="-":
            number=-number
        req(INT32_MIN<=number<=INT32_MAX,
            "constant unary result is outside the supported signed 32-bit range")
        return ("Integer",number)
    if kind=="Cmp":
        left=constant_value(node["l"])
        right=constant_value(node["r"])
        if left is None or right is None:
            return None
        a=int(left[1]);b=int(right[1]);op=node["op"]
        comparisons={"<":a<b,">":a>b,"<=":a<=b,">=":a>=b,
                     "==":a==b,"!=":a!=b}
        req(op in comparisons,"unsupported constant comparison operator "+repr(op))
        return ("Integer",int(comparisons[op]))
    if kind=="Bin":
        left=constant_value(node["l"])
        right=constant_value(node["r"])
        if left is None or right is None:
            return None
        a=int(left[1]);b=int(right[1]);op=node["op"]
        if op=="+": number=a+b
        elif op=="-": number=a-b
        elif op=="*": number=a*b
        elif op=="/":
            req(b!=0,"constant division by zero")
            quotient=abs(a)//abs(b)
            number=-quotient if (a<0) != (b<0) else quotient
        else:
            raise ValueError("unsupported constant operator "+repr(op))
        req(INT32_MIN<=number<=INT32_MAX,
            "constant binary result is outside the supported signed 32-bit range")
        return ("Integer",number)
    return None
TOK=re.compile(r'\s+|//[^\r\n]*|/\*[\s\S]*?\*/|(?P<str>"(?:\\.|[^"\\])*")|(?P<num>0[xX][0-9a-fA-F]+|[0-9]+)|(?P<id>[A-Za-z_][A-Za-z0-9_]*)|(?P<op>==|!=|<=|>=|[{}(),;.=+\-*/%<>!&])')
def lex(s):
    out=[];positions=[];p=0;line=1;column=1
    while p<len(s):
        m=TOK.match(s,p)
        req(m is not None,f"unsupported source token at {p}: {s[p:p+20]!r}")
        k=m.lastgroup;v=m.group()
        if k not in (None,"str","num","id","op"):
            p=m.end()
            continue
        if k is not None:
            out.append((k,v));positions.append({"line":line,"column":column})
        newline_count=v.count("\n")
        if newline_count:
            line+=newline_count
            column=len(v.rsplit("\n",1)[-1])+1
        else:
            column+=len(v)
        p=m.end()
    out.append(("eof","<eof>"));positions.append({"line":line,"column":column})
    return out,positions
class Parser:
    def __init__(self,s,temp,root_path=None,a4b_probe_enabled=False):
        self.fs={};self.order=[];self.main=[];self.slots=0;self.buffers=[]
        self.a4b_probe_enabled=a4b_probe_enabled
        self.alias={}
        for e in temp["entries"]:
            for n in e.get("source_names",[]):
                req(n not in self.alias,"duplicate intrinsic alias "+n);self.alias[n]=(e,None)
            for v in e.get("source_variants",[]):
                req(v["source_name"] not in self.alias,"duplicate intrinsic alias "+v["source_name"]);self.alias[v["source_name"]]=(e,v)
        self.modules=[]
        if root_path is None:
            self.root_directory=None
            tokens,positions=lex(s)
            self.modules=[{"path":"<memory>","tokens":tokens,"positions":positions,"body_start":0,"is_root":True,"sha256":None}]
        else:
            self.root_directory=Path(root_path).resolve().parent
            self._load_module_graph(Path(root_path),s)
        self.root_module=next(x for x in self.modules if x["is_root"])
        self.t=self.root_module["tokens"];self.positions=self.root_module["positions"]
        self.current_module=self.root_module;self.i=self.root_module["body_start"]
        self.known=set()
        for module in self.modules:
            tokens=module["tokens"]
            for index,token in enumerate(tokens[:-2]):
                if token==("id","fn") and tokens[index+1][0]=="id":
                    self.known.add(tokens[index+1][1])
                elif token==("id","export") and tokens[index+1]==("id","fn") and tokens[index+2][0]=="id":
                    self.known.add(tokens[index+2][1])

    def _load_module_graph(self,root_path,root_text):
        active=set()
        loaded=set()
        modules=[]
        def visit(path,is_root,text_override=None):
            canonical=path.resolve()
            key=str(canonical).casefold()
            req(key not in active,"cyclic module import detected at "+str(canonical))
            if key in loaded:
                req(not is_root,"root source was already loaded as an imported module")
                return
            req(canonical.is_file(),"imported source module does not exist: "+str(canonical))
            active.add(key)
            raw=text_override if text_override is not None else canonical.read_text(encoding="utf-8-sig")
            tokens,positions=lex(raw)
            cursor=0
            imports=[]
            while cursor<len(tokens) and tokens[cursor][1]=="import":
                req(tokens[cursor][0]=="id","malformed module import token")
                req(cursor+2<len(tokens) and tokens[cursor+1][0]=="str" and tokens[cursor+2][1]==";",
                    f"expected import 'relative-module.sharnou'; in {canonical}")
                try:
                    import_name=json.loads(tokens[cursor+1][1])
                except Exception as exc:
                    raise ValueError(f"invalid imported module path literal in {canonical}: {exc}") from exc
                import_path=Path(import_name)
                req(not import_path.is_absolute(),"absolute module import path is prohibited")
                imports.append(canonical.parent/import_path)
                cursor+=3
            modules.append({"path":str(canonical),"tokens":tokens,"positions":positions,"body_start":cursor,
                            "is_root":is_root,"sha256":hashlib.sha256(canonical.read_bytes()).hexdigest()})
            loaded.add(key)
            for target in imports:
                visit(target,False)
            active.remove(key)
        visit(root_path,True,root_text)
        self.modules=modules

    def display_source_path(self,path):
        if self.root_directory is None:
            return str(path)
        absolute=Path(path)
        try:
            return absolute.relative_to(self.root_directory).as_posix()
        except ValueError:
            return __import__("os").path.relpath(str(absolute),str(self.root_directory)).replace("\\","/")

    def source_module_records(self):
        return [{"path":self.display_source_path(module["path"]),
                 "sha256":module["sha256"],"is_root":module["is_root"]}
                for module in self.modules]
    def v(self):return self.t[self.i][1]
    def pop(self):x=self.t[self.i];self.i+=1;return x
    def eat(self,x):
        if self.v()==x:self.pop();return True
        return False
    def ex(self,x):req(self.eat(x),f"expected {x!r}, got {self.v()!r} at token {self.i}")
    def ident(self):
        k,v=self.pop();req(k=="id",f"expected identifier, got {v!r}");return v
    def typ(self):
        x=self.ident()
        if self.eat("<"):x+="<"+self.ident()+">";self.ex(">")
        return x
    def module(self):
        for module in self.modules:
            self.t=module["tokens"];self.positions=module["positions"]
            self.current_module=module;self.i=module["body_start"]
            while self.t[self.i][0]!="eof":
                if self.v()=="export":
                    self.pop()
                    self.ex("fn")
                    self.fn()
                elif self.v()=="fn":
                    self.fn()
                else:
                    req(module["is_root"],
                        "imported modules may contain function declarations only; executable statements belong in the root source")
                    x=self.stmt()
                    if x is not None:self.main.append(x)
        self.t=self.root_module["tokens"];self.positions=self.root_module["positions"]
        self.current_module=self.root_module;self.i=len(self.t)-1
        return self
    def fn(self):
        self.ex("fn");name=self.ident();req(name not in self.fs,"duplicate function "+name);self.ex("(");params=[]
        if self.v()!=")":
            while True:
                params.append((self.typ(),self.ident()))
                if not self.eat(","):break
        self.ex(")");self.ex("{")
        old=(self.slots,self.buffers);self.slots=len(params);self.buffers=[];body=[];ret=None
        while self.v()!="}":
            req(self.t[self.i][0]!="eof","unterminated function "+name)
            if self.v()=="return":
                req(ret is None,"multiple function returns "+name);self.pop();ret=self.expr();self.ex(";")
            else:
                x=self.stmt()
                if x is not None:body.append(x)
        self.ex("}")
        self.fs[name]={"name":name,"body":body,"return":ret,"slots":self.slots,"buffers":list(self.buffers)}
        self.order.append(name);self.slots,self.buffers=old
    def block(self):
        self.ex("{");a=[]
        while self.v()!="}":
            req(self.t[self.i][0]!="eof","unterminated block")
            x=self.stmt()
            if x is not None:a.append(x)
        self.ex("}");return a
    def stmt(self):
        k,v=self.t[self.i]
        if v=="{":return {"k":"Block","s":self.block()}
        req(k=="id",f"unsupported statement token {v!r}")
        if v=="if":
            self.pop();self.ex("(");c=self.expr();self.ex(")");t=self.block();e=self.block() if self.eat("else") else []
            return {"k":"If","e":c,"t":t,"f":e}
        if v=="while":
            self.pop();self.ex("(");c=self.expr();self.ex(")");return {"k":"While","e":c,"s":self.block()}
        if v=="print":
            self.pop();self.ex("(");e=self.expr();self.ex(")");self.ex(";");return {"k":"Print","e":e}
        if v=="let":
            self.pop();n=self.ident();self.ex("=");e=self.expr();self.ex(";");slot=self.slots;self.slots+=1
            var=e.get("variant") if e["k"]=="Call" else None
            if var is not None:
                req(e["builtin"]=="NativeBufferCreate" and len(e["a"])==1 and e["a"][0]["k"]=="Int","invalid NativeBuffer constructor AST")
                cap=e["a"][0]["n"];req(1<=cap<=4096,"NativeBuffer capacity outside 1..4096")
                width=1 if var["element_type"]=="U8" else 4;req(cap%width==0,"NativeBuffer capacity violates element width")
                self.buffers.append({"name":n,"slot":slot,"cap":cap,"type":var["element_type"],"access":var["access"]})
            return {"k":"Let","n":n,"slot":slot,"e":e}
        req(v!="return","return inside nested lexical block is unsupported")
        req(v not in ("else","import","fn"),"unexpected keyword "+v)
        n=self.ident();self.ex("=");e=self.expr();self.ex(";");return {"k":"Assign","n":n,"e":e}
    def expr(self):return self.cmp()
    def cmp(self):
        x=self.add()
        while self.v() in ("==","!=","<",">","<=",">="):
            op=self.pop()[1];x={"k":"Cmp","l":x,"r":self.add(),"op":op}
        return x
    def add(self):
        x=self.mul()
        while self.v() in ("+","-"):
            op=self.pop()[1];x={"k":"Bin","l":x,"r":self.mul(),"op":op}
        return x
    def mul(self):
        x=self.unary()
        while self.v() in ("*","/","%"):
            op=self.pop()[1];x={"k":"Bin","l":x,"r":self.unary(),"op":op}
        return x
    def unary(self):
        if self.v() in ("-","+","!","&"):
            operator=self.pop()[1]
            return {"k":"Unary","x":self.unary(),"op":operator}
        return self.primary()
    def primary(self):
        k,v=self.pop()
        if k=="num":return {"k":"Int","n":int(v,16) if v.lower().startswith("0x") else int(v)}
        if k=="str":
            try:return {"k":"Str","v":json.loads(v)}
            except Exception as e:raise ValueError("invalid string literal") from e
        if k=="id":
            token_position=self.positions[self.i-1]
            source_location={"source_file":self.display_source_path(self.current_module["path"]),
                             "line":int(token_position["line"]),
                             "column":int(token_position["column"])}
            if v=="null":return {"k":"Null"}
            if self.eat("("):
                args=[]
                if self.v()!=")":
                    while True:
                        args.append(self.expr())
                        if not self.eat(","):break
                self.ex(")")
                if v in self.alias:
                    e,var=self.alias[v]
                    return {"k":"Call","name":v,"builtin":e["builtin"],"entry":e,"variant":var,"a":args,**source_location}
                req(v in self.known,"unknown/non-contract intrinsic call "+v)
                return {"k":"Call","name":v,"builtin":None,"a":args,**source_location}
            return {"k":"Var","n":v}
        if v=="(":x=self.expr();self.ex(")");return x
        raise ValueError("unsupported expression "+v)
def temp_expr(node, parser, context, base_depth=0, ast_path="expression", call_sites=None):
    """Return live temporary high-water while independently recording each AST call."""
    if call_sites is None:
        call_sites=[]
    kind=node["k"]
    if kind in ("Int","Str","Var","Null"):
        return 0
    if kind=="Unary":
        return temp_expr(node["x"],parser,context,base_depth,ast_path+".operand",call_sites)
    if kind in ("Bin","Cmp"):
        left=temp_expr(node["l"],parser,context,base_depth,ast_path+".left",call_sites)
        right=temp_expr(node["r"],parser,context,base_depth+1,ast_path+".right",call_sites)
        return max(left,1+right)
    if kind=="Call":
        builtin=node["builtin"]
        args=node["a"]
        high=0
        if builtin is None:
            req(node["name"] in parser.known,"unresolved language call "+node["name"])
            for index,arg in enumerate(args):
                nested=temp_expr(arg,parser,context,base_depth+index,
                                 f"{ast_path}.arguments[{index}]",call_sites)
                high=max(high,index+nested,index+1)
            raw=0;aligned=0;regions=[];sizing_mode="none";length_constant=None;call_kind="language_function";target=node["name"]
        else:
            entry=node["entry"]
            mode=entry["evaluation_mode"]
            if mode=="compile_time":
                req(builtin=="NativeBufferCreate" and len(args)==1 and args[0]["k"]=="Int",
                    "invalid compile-time intrinsic AST "+builtin)
            elif mode=="direct_no_eval":
                req(builtin in ("NativeBufferGuardCorruptLeading","NativeBufferGuardCorruptTrailing") and
                    len(args)==1 and args[0]["k"]=="Var",
                    "invalid direct-no-evaluation intrinsic AST "+builtin)
            elif mode=="direct":
                for index,arg in enumerate(args):
                    nested=temp_expr(arg,parser,context,base_depth,
                                     f"{ast_path}.arguments[{index}]",call_sites)
                    high=max(high,nested)
            elif mode in ("staged","native_import"):
                for index,arg in enumerate(args):
                    nested=temp_expr(arg,parser,context,base_depth+index,
                                     f"{ast_path}.arguments[{index}]",call_sites)
                    high=max(high,index+nested,index+1)
                if mode=="native_import" and parser.a4b_probe_enabled and entry.get("a4b_probe_extra_slot",False):
                    high=max(high,len(args)+1)
            else:
                raise ValueError("unsupported temporary evaluation mode "+mode)
            high=max(high,int(entry["fixed_high_water_slots"]))
            raw=int(entry["scratch_byte_extent"])
            aligned=int(entry["aligned_extent_bytes"])
            regions=list(entry.get("regions",[]))
            sizing_mode="contract"
            length_constant=None
            if builtin=="MemoryFill":
                req(len(args)==2,"MemoryFill AST must have exactly two arguments")
                length=constant_value(args[0])
                if length is not None and length[0]=="Integer" and 0<=int(length[1])<=4096:
                    length_constant=int(length[1])
                    raw=length_constant
                    aligned=au(raw,16) if raw else 0
                    regions=[]
                    for region in entry.get("regions",[]):
                        start=int(region["start_offset_bytes"])
                        end=min(int(region["end_offset_exclusive_bytes"]),raw)
                        if start<end:
                            regions.append({
                                "name":str(region["name"]),
                                "start_offset_bytes":start,
                                "end_offset_exclusive_bytes":end,
                                "operation":str(region["operation"]),
                                "alignment_bytes":int(region["alignment_bytes"]),
                            })
                    sizing_mode="constant_length"
                else:
                    req(int(entry["scratch_byte_extent"])==4096 and
                        int(entry["aligned_extent_bytes"])==4096,
                        "MemoryFill contract maximum must remain 4096 bytes")
                    sizing_mode="contract_maximum"
            call_kind="native_import" if mode=="native_import" else ("compile_time_intrinsic" if mode=="compile_time" else "builtin_intrinsic")
            target=""
        if builtin!="NativeBufferCreate" and context["buffers"]:
            high=max(high,1)
        call_sites.append({
            "ast_path":ast_path,
            "call_kind":call_kind,
            "source_file":node.get("source_file",""),
            "line":int(node.get("line",0)),
            "column":int(node.get("column",0)),
            "source_name":node["name"],
            "builtin_identity":builtin or "language_function",
            "function_target":target,
            "temp_slots_required_from_base":high,
            "scratch_byte_extent":raw,
            "scratch_aligned_extent_bytes":aligned,
            "scratch_sizing_mode":sizing_mode,
            "scratch_length_constant":length_constant,
            "frame_is_separate_for_language_function":builtin is None,
            "regions":[
                {
                    "name":str(region["name"]),
                    "start_offset_bytes":int(region["start_offset_bytes"]),
                    "end_offset_exclusive_bytes":int(region["end_offset_exclusive_bytes"]),
                    "operation":str(region["operation"]),
                    "alignment_bytes":int(region["alignment_bytes"]),
                }
                for region in regions
            ],
        })
        return high
    raise ValueError("unsupported AST expression kind "+kind)

def temp_rows(rows,parser,context,ast_path="body",call_sites=None):
    if call_sites is None:
        call_sites=[]
    high=0
    for index,statement in enumerate(rows):
        path=f"{ast_path}.statements[{index}]"
        kind=statement["k"]
        if kind in ("Let","Assign","Print"):
            expression=statement["e"]
            demand=temp_expr(expression,parser,context,0,path+".expression",call_sites)
            high=max(high,demand)
        elif kind=="Block":
            high=max(high,temp_rows(statement["s"],parser,context,path+".block",call_sites))
        elif kind=="If":
            condition=temp_expr(statement["e"],parser,context,0,path+".condition",call_sites)
            then_demand=temp_rows(statement["t"],parser,context,path+".then",call_sites)
            else_demand=temp_rows(statement["f"],parser,context,path+".else",call_sites)
            high=max(high,condition,then_demand,else_demand)
        elif kind=="While":
            condition=temp_expr(statement["e"],parser,context,0,path+".condition",call_sites)
            body=temp_rows(statement["s"],parser,context,path+".body",call_sites)
            high=max(high,condition,body)
        else:
            raise ValueError("unsupported AST statement "+kind)
    return high

def frame_plan(c,p):
    ctx={"buffers":c["buffers"]}
    call_sites=[]
    ts=temp_rows(c["body"],p,ctx,"body",call_sites)
    if c["return"] is not None:
        ts=max(ts,temp_expr(c["return"],p,ctx,0,"return",call_sites))
    req(0<=ts<=1024,"temporary high-water exceeds contract")
    raw=max((int(site["scratch_byte_extent"]) for site in call_sites),default=0)
    al=max((int(site["scratch_aligned_extent_bytes"]) for site in call_sites),default=0)
    pos=0x80+c["slots"]*16+ts*16
    end=pos+al
    req(pos>=0x80 and end<=MAX_FRAME,"AST scratch interval exceeds 1 MiB")
    for site in call_sites:
        for region in site["regions"]:
            region["absolute_start_offset"]=pos+region["start_offset_bytes"]
            region["absolute_end_offset_exclusive"]=pos+region["end_offset_exclusive_bytes"]
            req(region["absolute_start_offset"]%region["alignment_bytes"]==0,
                f"unaligned intrinsic interval {region['name']} at {site['ast_path']}")
            req(region["absolute_end_offset_exclusive"]<=end,
                f"intrinsic interval {region['name']} exceeds function scratch high-water")
    bufs=[]
    if c["buffers"]:
        base=au(max(0x100,end),16);cur=base
        local_end=0x80+c["slots"]*16
        for b in c["buffers"]:
            align=1 if b["type"]=="U8" else 4
            desc=0x80+b["slot"]*16
            req(desc%16==0 and desc+16<=local_end,
                "NativeBuffer descriptor overlaps local/temp storage")
            req(local_end<=pos,"local/temp storage overlaps scratch start")
            payload=au(cur+16,align);leading=payload-16
            trailing=payload+b["cap"];stop=trailing+16;nxt=au(stop,16)
            req(leading>=base and nxt<=MAX_FRAME,
                "NativeBuffer leading/payload/trailing extent overlaps scratch or exceeds 1 MiB")
            bufs.append({"name":b["name"],"descriptor":desc,"leading":leading,"payload":payload,
                         "trailing":trailing,"end":stop,"next":nxt,"capacity":b["cap"],
                         "element_type":b["type"],"access":b["access"]})
            cur=nxt
        required=max(base,cur)
    else:
        base=None;required=max(0xF8,end)
    req(required<=MAX_FRAME,"required local frame extent exceeds 1 MiB")
    return {"symbol":c["name"],"slots":c["slots"],"temps":ts,"scratch_pos":pos,
            "scratch_raw":raw,"scratch_aligned":al,"scratch_end":end,"required":required,
            "buffer_base":base,"buffers":bufs,"call_sites":call_sites}
class PE:
    def __init__(self,path):
        self.d=Path(path).read_bytes();d=self.d
        req(d[:2]==b"MZ" and len(d)>0x100,"invalid DOS header")
        pe=struct.unpack_from("<I",d,0x3c)[0];req(d[pe:pe+4]==b"PE\0\0","invalid PE signature")
        machine,n,_,_,_,optsz,_=struct.unpack_from("<HHIIIHH",d,pe+4)
        req(machine==0x8664,"PE is not AMD64");o=pe+24;req(struct.unpack_from("<H",d,o)[0]==0x20b,"PE is not PE32+")
        self.stack_reserve=struct.unpack_from("<Q",d,o+72)[0]
        self.stack_commit=struct.unpack_from("<Q",d,o+80)[0]
        req(self.stack_reserve==0x400000,
            f"SizeOfStackReserve is {self.stack_reserve:#x}, expected 0x400000")
        req(self.stack_commit==0x1000,
            f"SizeOfStackCommit is {self.stack_commit:#x}, expected 0x1000")
        self.headers=struct.unpack_from("<I",d,o+60)[0];nd=struct.unpack_from("<I",d,o+108)[0];req(nd>=4,"missing exception directory")
        self.exc=struct.unpack_from("<II",d,o+112+24)
        self.sec={}
        sb=o+optsz
        for i in range(n):
            x=sb+i*40
            name=d[x:x+8].split(b"\0")[0].decode()
            vs,va,rs,rp=struct.unpack_from("<IIII",d,x+8)
            req(rp+rs<=len(d),f"section {name} raw range exceeds PE file")
            req(name not in self.sec,f"duplicate PE section {name}")
            self.sec[name]=(va,vs,rp,rs)
        req(all(x in self.sec for x in (".text",".pdata",".xdata")),"missing PE sections")
        pdata_va,_,pdata_raw,pdata_size=self.sec[".pdata"]
        req(self.exc[0]>=pdata_va and self.exc[0]+self.exc[1]<=pdata_va+pdata_size,
            "exception directory is not fully backed by the .pdata raw section")
        req(self.exc[0]>0 and self.exc[1]>0 and self.exc[1]%12==0,"invalid exception directory")
    def off(self,rva,size=1):
        req(rva>=0 and size>=0,"negative RVA/size")
        if rva<self.headers:
            req(rva+size<=len(self.d),"RVA beyond headers")
            return rva
        for n,(va,vs,rp,rs) in self.sec.items():
            if va<=rva and rva+size<=va+rs:
                o=rp+rva-va
                req(o+size<=len(self.d),"RVA outside section raw data")
                return o
        raise ValueError("RVA not mapped to raw PE bytes: "+hex(rva))
    def pdata(self):
        off=self.off(*self.exc);a=[]
        for i in range(0,self.exc[1],12):
            b,e,u=struct.unpack_from("<III",self.d,off+i);req(b<e,"empty .pdata range");a.append({"b":b,"e":e,"u":u})
        a.sort(key=lambda x:x["b"])
        for x,y in zip(a,a[1:]):req(x["e"]<=y["b"],"overlapping .pdata ranges")
        return a
    def unwind(self,rva):
        xva,_,_,xraw=self.sec[".xdata"]
        req(rva>=xva and rva+4<=xva+xraw,"UNWIND_INFO RVA is outside .xdata raw section")
        o=self.off(rva,4);v,prolog,count,fr=struct.unpack_from("<BBBB",self.d,o)
        req(v&7==1 and v>>3==0,"unsupported UNWIND_INFO version/flags");req(prolog>0,"zero prologue")
        w=list(struct.unpack_from("<"+"H"*count,self.d,o+4)) if count else []
        i=0;push=[];alloc=[];setfp=0;ops=[];alloc_encoding=None
        while i<count:
            primary_index=i
            x=w[i];i+=1;off=x&255;op=(x>>8)&15;info=x>>12;payload=[]
            req(0<off<=prolog,"UNWIND_CODE operation offset lies outside the encoded prologue")
            if op==0:push.append(info)
            elif op==1:
                if info==0:
                    req(i<count,"truncated UWOP_ALLOC_LARGE");payload=[w[i]];payload_indices=[i];i+=1;size=payload[0]*8
                    req(0x88<=size<=0x7fff8,"noncanonical UWOP_ALLOC_LARGE OpInfo0")
                elif info==1:
                    req(i+1<count,"truncated UWOP_ALLOC_LARGE");payload=w[i:i+2];payload_indices=[i,i+1];i+=2;size=payload[0]|(payload[1]<<16)
                    req(0x80000<=size<=0xFFFFFFF8 and size%8==0,"noncanonical UWOP_ALLOC_LARGE OpInfo1")
                else:raise ValueError("reserved UWOP_ALLOC_LARGE OpInfo")
                alloc.append(size)
                alloc_encoding={"operation":op,"op_info":info,"primary_slot_index":primary_index,"payload_slot_indices":payload_indices,"size":size}
            elif op==2:
                alloc.append(info*8+8)
                alloc_encoding={"operation":op,"op_info":info,"primary_slot_index":primary_index,"payload_slot_indices":[],"size":info*8+8}
            elif op==3:setfp+=1
            elif op in (4,8):req(i<count,"truncated unwind payload");payload=[w[i]];i+=1
            elif op in (5,9):req(i+1<count,"truncated unwind far payload");payload=w[i:i+2];i+=2
            elif op==10:pass
            else:raise ValueError("unsupported UWOP opcode "+str(op))
            ops.append((off,op,info,payload))
        reg=fr&15;offset=(fr>>4)*16
        req(reg==5 and offset==0xf0,"unwind frame register is not RBP+0xF0")
        req(setfp==1 and push.count(5)==1 and len(alloc)==1,"unwind info lacks exactly one RBP push/frame allocation")
        if alloc_encoding is None:raise ValueError("UNWIND_INFO allocation encoding was not captured")
        indices=alloc_encoding["payload_slot_indices"] if alloc_encoding["operation"]==1 else [alloc_encoding["primary_slot_index"]]
        alloc_encoding["file_offsets"]=[o+4+index*2 for index in indices]
        return {"prolog":prolog,"pushes":push,"alloc":alloc[0],"ops":ops,
                "raw_slot_words":w,"unwind_file_offset":o,"allocation_encoding":alloc_encoding}
def decode_text_pushes(prologue, symbol):
    """Decode the compiler's bounded nonvolatile PUSH prefix from raw .text."""
    single={0x53:3,0x55:5,0x56:6,0x57:7}
    rex_b={0x54:12,0x55:13,0x56:14,0x57:15}
    registers=[]
    cursor=0
    while cursor<len(prologue):
        byte=prologue[cursor]
        if byte in single:
            registers.append(single[byte])
            cursor+=1
            continue
        if byte==0x41 and cursor+1<len(prologue) and prologue[cursor+1] in rex_b:
            registers.append(rex_b[prologue[cursor+1]])
            cursor+=2
            continue
        break
    req(registers and registers[0]==5 and registers.count(5)==1,
        f"{symbol} .text prologue does not begin with exactly one mandatory PUSH RBP")
    return registers,cursor

def verify_one(pe,pdata,row,plan):
    trva,tvs,traw,trs=pe.sec[".text"];start=int(row["code_start_offset"]);end=int(row["code_end_offset"])
    req(0<=start<end<=max(tvs,trs),plan["symbol"]+" code locator outside .text")
    b=trva+start;e=trva+end;matches=[x for x in pdata if x["b"]==b]
    req(len(matches)==1,plan["symbol"]+" .pdata mapping is not unique");rf=matches[0];req(rf["e"]==e,plan["symbol"]+" .pdata range disagrees with code locator")
    u=pe.unwind(rf["u"])
    off=pe.off(b,u["prolog"]);pro=pe.d[off:off+u["prolog"]]
    text_pushes,push_prefix_size=decode_text_pushes(pro,plan["symbol"])
    req(sorted(text_pushes)==sorted(u["pushes"]),
        f"{plan['symbol']} .text PUSH register set {text_pushes} differs from .xdata {u['pushes']}")
    n=len(text_pushes)-1
    computed=au(plan["required"]+8*n,16)-8*n
    req(computed<=MAX_FRAME and computed>=plan["required"],"frame alignment/cap failure")
    req(u["alloc"]==computed,f"{plan['symbol']} .xdata allocation {u['alloc']:#x} != AST-derived {computed:#x} (required={plan['required']:#x}, extra pushes={n})")
    req((computed+8*n)%16==0 and (8*len(text_pushes)+computed)%16==8,"Win64 stack alignment invariant failed")
    subs=[]
    for pos in range(len(pro)):
        if pro[pos:pos+3]==b"\x48\x81\xec" and pos+7<=len(pro):
            subs.append((struct.unpack_from("<I",pro,pos+3)[0],pos,7,"imm32"))
        elif pro[pos:pos+3]==b"\x48\x83\xec" and pos+4<=len(pro):
            immediate=struct.unpack_from("<b",pro,pos+3)[0]
            req(immediate>0,plan["symbol"]+" has nonpositive short SUB RSP immediate")
            subs.append((immediate,pos,4,"imm8"))
    req(len(subs)==1,plan["symbol"]+" prologue must contain exactly one SUB RSP immediate")
    text_frame,sub_offset,sub_length,sub_encoding=subs[0]
    req(text_frame==computed,plan["symbol"]+" .text SUB RSP immediate differs from AST-derived frame")
    req(text_frame==u["alloc"],plan["symbol"]+" .text SUB RSP immediate differs from .xdata unwind allocation")
    alloc_instruction=pro[sub_offset:sub_offset+sub_length]
    probe=False
    if computed>=0x1000:
        probe=True;cursor=0
        seq=[b"\x49\x89\xe2",b"\x49\x81\xea"+struct.pack("<I",computed),b"\x48\x89\xe0",b"\x48\x2d\x00\x10\x00\x00",b"\x4c\x39\xd0",b"\x0f\x86",b"\x85\x00",b"\xe9",b"\x4c\x89\xd0",b"\x85\x00",alloc_instruction]
        for fragment in seq:
            at=pro.find(fragment,cursor);req(at>=0,plan["symbol"]+" missing/reordered 4 KiB probe fragment "+fragment.hex());cursor=at+len(fragment)
    return {"symbol":plan["symbol"],"slots":plan["slots"],"temp_high_water":plan["temps"],"scratch_position":plan["scratch_pos"],"scratch_raw":plan["scratch_raw"],"scratch_aligned":plan["scratch_aligned"],"required_local":plan["required"],"frame_size":computed,"text_frame_size":text_frame,"xdata_frame_size":u["alloc"],"sub_encoding":sub_encoding,"sub_file_offset":off+sub_offset+3,"sub_immediate_size":sub_length-3,"unwind_file_offset":u["unwind_file_offset"],"allocation_encoding":u["allocation_encoding"],"pushes":u["pushes"],"text_pushes":text_pushes,"push_prefix_size":push_prefix_size,"probe_4k_verified":probe,"code_range":[start,end],"ast_call_sites":plan["call_sites"]}
def main():
    ap=argparse.ArgumentParser()
    for x in ("source","pe","metadata","scratch-contract","temp-contract"):ap.add_argument("--"+x,required=True)
    ap.add_argument("--a4b-call-boundary-probe",action="store_true",
                    help="account for the explicitly enabled A4-B caller-local canary slot")
    ap.add_argument("--report",help="optional JSON verification report output path")
    a=ap.parse_args()
    rd=lambda p:json.loads(Path(p).read_text(encoding="utf-8-sig"))
    sc,tc,meta=rd(a.scratch_contract),rd(a.temp_contract),rd(a.metadata)
    req(sc.get("schema")=="sharnou.compiler.native-scratch-contract.v1" and sc.get("contract_version")==1,"bad #260 scratch contract schema")
    audit=sc.get("audit",{})
    req(audit.get("source_commit")=="59c2d654f81ce5ee3046bf5ae6e53ec622ac7781" and audit.get("source_git_blob_sha1")=="f481752b79b37406369a868fa2be23422661d2b8","scratch contract is not accepted R1.1 baseline")
    req(audit.get("frame_limit_bytes")==MAX_FRAME and audit.get("scratch_base_alignment_bytes")==16,"scratch contract limit/alignment changed")
    req(tc.get("schema")=="sharnou.compiler.native-temp-contract.v1" and tc.get("contract_version")==1,"bad temp contract schema")
    req(tc.get("source_audit",{}).get("base_source_commit")==audit.get("source_commit") and tc.get("source_audit",{}).get("base_source_git_blob_sha1")==audit.get("source_git_blob_sha1"),"temp contract base does not match #260")
    scratch_entries=sc["emitter_cases"]+sc["special_dispatch"]
    scratch_by={}
    for entry in scratch_entries:
        name=entry.get("builtin")
        req(isinstance(name,str) and name and name not in scratch_by,
            "duplicate/invalid #260 scratch builtin identity "+repr(name))
        raw=int(entry["scratch_byte_extent"]);aligned=int(entry["aligned_extent_bytes"])
        expected_aligned=au(raw,16) if raw else 0
        req(raw>=0 and aligned==expected_aligned,
            "#260 raw/aligned scratch extent mismatch for "+name)
        max_end=0
        for region in entry.get("regions",[]):
            start=int(region["start_offset_bytes"]);end=int(region["end_offset_exclusive_bytes"])
            req(0<=start<end<=raw,"#260 scratch interval outside declared extent for "+name)
            max_end=max(max_end,end)
        req((raw==0 and not entry.get("regions",[])) or (raw>0 and max_end==raw),
            "#260 scratch regions do not reach declared extent for "+name)
        scratch_by[name]=entry
    req(set(scratch_by)==set(sc.get("builtin_registry_identities",[])),
        "#260 scratch entries differ from frozen builtin registry")
    tids={x["builtin"] for x in tc["entries"]}
    req(tids==set(scratch_by),"scratch/temp builtin sets differ")
    # Build the independent lookup by joining two independent manifests.
    # Temporary evaluation modes/aliases come from R1.2; byte extents and
    # named intervals come only from the accepted #260 scratch contract.
    for entry in tc["entries"]:
        frozen=scratch_by[entry["builtin"]]
        entry["scratch_byte_extent"]=int(frozen["scratch_byte_extent"])
        entry["aligned_extent_bytes"]=int(frozen["aligned_extent_bytes"])
        entry["regions"]=frozen.get("regions",[])
    p=Parser(Path(a.source).read_text(encoding="utf-8-sig"),tc,
             root_path=a.source,a4b_probe_enabled=a.a4b_call_boundary_probe).module();pe=PE(a.pe);pdata=pe.pdata()
    loc={}
    for r in meta.get("functions",[]):
        s=r.get("symbol");req(isinstance(s,str) and s not in loc,"invalid/duplicate symbol locator");loc[s]=r
    contexts=[{"name":"__entry","body":p.main,"return":None,"slots":p.slots,"buffers":p.buffers}]+[p.fs[n] for n in p.order]
    req(set(loc)=={x["name"] for x in contexts},"source function set differs from code locators")
    plans=[frame_plan(c,p) for c in contexts];results=[verify_one(pe,pdata,loc[x["symbol"]],x) for x in plans]
    req(len(results)==len(pdata),".pdata count differs from AST function/entry count")
    report={"schema":"sharnou.compiler.ast-to-pe-frame-verification.v1",
      "pe_size_of_stack_reserve":pe.stack_reserve,
      "pe_size_of_stack_commit":pe.stack_commit,
      "source_sha256":hashlib.sha256(Path(a.source).read_bytes()).hexdigest(),
      "pe_sha256":hashlib.sha256(Path(a.pe).read_bytes()).hexdigest(),
      "scratch_contract_sha256":hashlib.sha256(Path(a.scratch_contract).read_bytes()).hexdigest(),
      "temp_contract_sha256":hashlib.sha256(Path(a.temp_contract).read_bytes()).hexdigest(),
      "source_modules":p.source_module_records(),
      "functions":results,"function_count":len(results),
      "independent_ast_to_text_xdata_match":True,"ledger_used_only_for_code_range_mapping":True}
    payload=json.dumps(report,sort_keys=True,separators=(",",":"))
    if a.report:
        Path(a.report).write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print(payload)
    print(f"PASS_A4_C4_AST_TO_PE functions={len(results)} large_probe_frames={sum(x['probe_4k_verified'] for x in results)}")
if __name__=="__main__":
    try:main()
    except Exception as e:print("FAIL_A4_C4_AST_TO_PE: "+str(e),file=sys.stderr);sys.exit(2)
