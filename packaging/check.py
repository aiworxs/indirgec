from libs import links,P
import sys,os
root=P(sys.argv[1]).resolve()
bad=[]
count=0
for f in root.rglob('*'):
    if f.is_symlink():bad.append((f,'symlink'))
    if not f.is_file():continue
    if f.suffix in ('.so','.dylib') or (f.stat().st_mode & 0o111):
        with f.open('rb') as r: magic=r.read(4)
        if magic not in (bytes.fromhex('cffaedfe'),bytes.fromhex('cafebabe'),bytes.fromhex('cafebabf')): continue
        count+=1
        for idx,ref in enumerate(links(f)):
            if idx==0 and f.suffix=='.dylib' and ref.startswith('/DLC/PIL/.dylibs/') and f.name==P(ref).name:continue
            if ref.startswith('/usr/lib/') or ref.startswith('/System/'):continue
            if ref.startswith('@rpath/libswift'):continue
            dest=P(ref.replace('@loader_path',str(f.parent))).resolve()
            if not dest.is_relative_to(root) or not dest.exists():bad.append((str(f.relative_to(root)),ref))
print(count,'executables and libraries',len(bad),'issues',bad[:8])
assert count>100 and not bad
