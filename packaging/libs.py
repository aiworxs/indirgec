import subprocess as sp, pathlib, os
P=pathlib.Path
def out(*args): return sp.check_output(args,text=True)
def links(path):
    return [x.strip().split(' (compatibility version')[0] for x in out('otool','-arch','arm64','-L',path).splitlines() if x.startswith('\t') and not x.strip().startswith(('/usr/lib/','/System/'))]
def library_tree():
    seen={}
    queue=[P('/opt/homebrew/bin/'+n) for n in ['ffmpeg','ffprobe']]
    while queue:
        src=queue.pop(0)
        if src.name in seen:
            assert seen[src.name][0].resolve()==src.resolve(),src
            continue
        deps=links(src)
        seen[src.name]=src,deps
        for ref in deps:
            rel=P(ref)
            if ref.startswith('@rpath/') or ref.startswith('@loader_path/'):
                rel=src.resolve().parent / rel.name
            assert rel.is_file(),(src,ref)
            queue.append(rel)
    return seen
if __name__=='__main__':
    data=library_tree()
    for k,(p,deps) in data.items():print(k,p.resolve().parts[4],round(p.stat().st_size/1e6,1))
