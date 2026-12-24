import os,plistlib,shutil,subprocess as sp,sys,zipfile,re,hashlib
from libs import P,links,library_tree,out
root=P.cwd()
repo=P(__file__).resolve().parents[1]
src=repo/'src'
base=P(sys.argv[1]).resolve()
app=root/'send'/'indirgec.app'
contents=app/'Contents'
mac=contents/'MacOS'
res=contents/'Resources'
runtime=res/'runtime'
bin=runtime/'bin'
lib=runtime/'lib'
docs=res/'Licenses'
framework=P('/Library/Frameworks/Python.framework/Versions/3.13')
stdlib=lib/'python3.13'
for d in [bin,lib,docs,mac]:d.mkdir(parents=True,exist_ok=True)
def run(*args):
    p=sp.run(list(map(str,args)),capture_output=True,text=True)
    if p.returncode:print(p.stdout[-650:],p.stderr[-1200:]);raise ValueError(args[:3])
def sign(file):run('codesign','--force','-s','-',file)
def cp(a,b):
    a=P(a)
    if b.is_dir():b=b/a.name
    shutil.copyfile(a,b)
    b.chmod(0o755 if os.access(a,os.X_OK) else 0o644)
    return b
def arm(a,b):
    if 'x86_64' in out('lipo','-archs',a):
        run('lipo',a,'-thin','arm64','-output',b)
        b.chmod(0o755)
    else:cp(a,b)
def change(p,args):
    if args:run('install_name_tool',*args,p)
    sign(p)
def swift():
    info=plistlib.loads((repo/'resources/Info.plist').read_bytes())
    info['LSMinimumSystemVersion']='26.0'
    info['CFBundleVersion']='14'
    (contents/'Info.plist').write_bytes(plistlib.dumps(info))
    cp(repo/'resources/indirgec.icns',res)
    body=(src/'indirgec.swift').read_text()
    body=body[:body.index('let python =')]+'let python = Bundle.main.resourceURL!.appendingPathComponent("runtime/bin/python3.13").path\n'+body[body.index('struct Event:'):]
    (root/'indirgec.swift').write_text(body)
    run('swiftc','-parse-as-library','-module-cache-path',repo/'.build/SwiftCache','-target','arm64-apple-macosx26.0','-file-prefix-map',str(repo)+'=.','-file-prefix-map',str(root)+'=.','indirgec.swift',src/'Studio.swift',src/'Hook.swift','-o',mac/'indirgec')
    for original,dest in [('build/lyric-sync',mac),('build/bin/whisper-cli',bin)]:
        f=cp(original,dest)
        assert not links(f)
        sign(f)
def scripts():
    worker=(src/'worker.py').read_text().replace('tools = "/opt/homebrew/bin"',"""tools = str(here/'runtime'/'bin')
os.environ['SSL_CERT_FILE'] = str(here/'engine'/'certifi'/'cacert.pem')
""")
    (res/'worker.py').write_text(worker)
    studio=(src/'studio.py').read_text().replace("TOOLS=Path('/opt/homebrew/bin')","TOOLS=HERE/'runtime'/'bin'")
    (res/'studio.py').write_text(studio)
def engine():
    model='ggml-large-v3-turbo-q5_0.bin'
    if not (res/model).exists():cp(base/model,res)
    assert hashlib.file_digest((res/model).open('rb'),'sha256').hexdigest()=='394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2'
    shutil.copytree(base/'engine',res/'engine',ignore=shutil.ignore_patterns('bin','share','*.pyc','__pycache__','.DS_Store'),dirs_exist_ok=True,copy_function=shutil.copyfile)
    for f in (res/'engine').rglob('*'):
        if f.suffix in ['.so','.dylib']:
            f.chmod(0o755)
            sign(f)
def ff():
    data=library_tree()
    for name,(source,deps) in data.items():
        exe=name in ['ffmpeg','ffprobe']
        path=cp(source,(bin if exe else lib)/name)
        args=[] if exe else ['-id','@loader_path/'+name]
        for dep in deps:
            if P(dep).name!=name:args.extend(['-change',dep,'@loader_path/'+('../lib/' if exe else '')+P(dep).name])
        change(path,args)
    for directory in set(a.resolve().parents[1] for a,_ in data.values()):
        dest=docs/directory.parent.name
        dest.mkdir(exist_ok=True)
        for f in directory.iterdir():
            if f.is_file() and f.name.startswith(('COPYING','LICENSE','NOTICE','PATENTS','AUTHORS')):cp(f,dest)
        formula=next((directory/'.brew').glob('*.rb'))
        cp(formula,dest)
    arm('/usr/local/bin/node',bin/'node')
    sign(bin/'node')
    for a in ['model-LICENSE','node-LICENSE','openssl-3-LICENSE']:cp(a,docs)
    cp('whisper.cpp-1.9.6/LICENSE',docs/'whisper.cpp-LICENSE')
    (docs/'Components.txt').write_text('FFmpeg and its libraries: upstream source URLs and checksums in the respective Homebrew formulas. The Mach-O library paths have been relocated for this package.\nNode.js v24.16.0 https://nodejs.org/dist/v24.16.0/\nwhisper.cpp v1.9.6 https://github.com/ggml-org/whisper.cpp/tree/v1.9.6\nWhisper large-v3-turbo q5_0 https://huggingface.co/ggerganov/whisper.cpp\nPython '+sys.version.split()[0]+' https://www.python.org/ (license in runtime/lib/python3.13/LICENSE.txt)\nPython packages: see engine/*.dist-info and runtime/lib/python3.13/site-packages.\n')
def python():
    shutil.copytree(framework/'lib/python3.13',stdlib,ignore=shutil.ignore_patterns('test','tests','__pycache__','*.pyc','site-packages','idlelib','tkinter','turtledemo','_tkinter*','config-3.13-darwin','ensurepip','.DS_Store'),dirs_exist_ok=True,copy_function=shutil.copyfile)
    wheel=next((framework/'lib/python3.13/ensurepip/_bundled').glob('pip-*.whl'))
    with zipfile.ZipFile(wheel) as z:z.extractall(stdlib/'site-packages')
    paths=[(framework/'Python',lib/'libpython3.13.dylib')]
    paths.extend((framework/'lib'/name,lib/name) for name in ['libssl.3.dylib','libcrypto.3.dylib'])
    paths.extend((framework/'lib'/f.relative_to(lib),f) for f in (stdlib/'lib-dynload').glob('*.so'))
    for srcfile,dest in paths:
        arm(srcfile,dest)
        args=['-id','@loader_path/'+dest.name] if dest.suffix=='.dylib' else []
        for dep in links(dest):
            if dep==str(srcfile):continue
            mapped='libpython3.13.dylib' if P(dep).name=='Python' else P(dep).name
            args.extend(['-change',dep,'@loader_path/'+os.path.relpath(lib/mapped,dest.parent)])
        change(dest,args)
if __name__=='__main__':
    swift()
    scripts()
    engine()
    ff()
    python()
