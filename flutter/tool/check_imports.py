# Checks that every file imports the app classes and functions it uses. Run: python3 tool/check_imports.py .
# Not a compiler: it only catches a missing import. Run `flutter analyze` for the real thing.
import re,os,glob,sys
root=sys.argv[1]
files={}
for f in glob.glob(root+'/**/*.dart',recursive=True):
    files[os.path.normpath(f)]=open(f,encoding='utf-8').read()
def strip(src):
    src=re.sub(r"//.*","",src)
    src=re.sub(r"'(?:\\.|[^'\\\n])*'","''",src)
    src=re.sub(r'"(?:\\.|[^"\\\n])*"','""',src)
    return src
defs={}  # name -> file
for f,s in files.items():
    if '/lib/' not in '/'+f: continue
    t=strip(s)
    for m in re.finditer(r"^(?:abstract\s+|final\s+|base\s+|sealed\s+)*(?:class|enum|mixin|extension type|typedef)\s+(\w+)",t,re.M):
        defs.setdefault(m.group(1),set()).add(f)
    for m in re.finditer(r"^(?:const|final)\s+(?:[\w<>?,\s]+?\s)?(k[A-Z]\w*)\s*=",t,re.M):
        defs.setdefault(m.group(1),set()).add(f)
    for m in re.finditer(r"^(?:[\w<>?,]+\s+)(\w+)\s*\([^;{]*\)\s*(?:async\s*)?(?:\{|=>)",t,re.M):
        n=m.group(1)
        if n[0].islower() and n not in('main','if','for','while','switch','return'):
            defs.setdefault(n,set()).add(f)
def imports(f):
    s=files[f]; out=set()
    for m in re.finditer(r"^(import|export)\s+'([^']+)'(.*?);",s,re.M|re.S):
        kind,p,rest=m.groups()
        if p.startswith('package:gaamtachi/'):
            tgt=os.path.normpath(os.path.join(root,'lib',p[len('package:gaamtachi/'):]))
        elif p.startswith(('package:','dart:')): continue
        else: tgt=os.path.normpath(os.path.join(os.path.dirname(f),p))
        out.add((kind,tgt,rest))
    return out
def visible(f,seen=None):
    vis={f}
    for kind,tgt,rest in imports(f):
        if tgt in files: vis|=exports(tgt,set())|{tgt}
    return vis
def exports(f,seen):
    if f in seen: return set()
    seen.add(f); r=set()
    for kind,tgt,rest in imports(f):
        if kind=='export' and tgt in files: r|={tgt}|exports(tgt,seen)
    return r
bad=0
for f,s in sorted(files.items()):
    t=strip(s)
    vis=visible(f)
    # parts of own file
    for name,fs in defs.items():
        if not re.search(r'(?<![\w.$])'+re.escape(name)+r'\b',t): continue
        if f in fs: continue
        if any(x in vis for x in fs): continue
        # local variable/param with same name? skip lowercase names (too noisy) unless called
        if name[0].islower() and not re.search(r'(?<![\w.$])'+re.escape(name)+r'\s*\(',t): continue
        # declared locally?
        if re.search(r'\b(?:final|var|const|String|int|bool|Future<\w+>|void)\s+'+re.escape(name)+r'\b',t): continue
        print(f"{f}: uses {name} defined in {sorted(fs)} but not imported"); bad+=1
print('problems',bad)
