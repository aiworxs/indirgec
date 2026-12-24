import sys, os, re, json, time, tempfile, pathlib, subprocess, shutil, signal
from urllib.parse import urlsplit
Path = pathlib.Path
here = Path(__file__).resolve().parent
base = Path.home() / "Library/Application Support/TiniMac"
tools = "/opt/homebrew/bin"
os.environ['PATH'] = tools + ':/usr/bin:/bin:/usr/sbin:/sbin'
os.environ['NO_COLOR'] = '1'

def send(kind, text="", progress=-1):
    print(json.dumps(dict(kind=kind,text=str(text),progress=progress)),flush=True)

def update():
    base.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as d:
        subprocess.run([sys.executable,'-I','-m','pip','install','--isolated','--disable-pip-version-check','--no-compile','--no-cache-dir','--only-binary=:all:','--target',d,'yt-dlp[default]'],check=True,stdout=subprocess.DEVNULL,timeout=180)
        version=subprocess.check_output([sys.executable,'-I','-B','-c','import sys;sys.path.insert(0,sys.argv[1]);import yt_dlp,yt_dlp_ejs;print(yt_dlp.version.__version__)',d],text=True).strip()
        if not re.fullmatch(r'[0-9.]+',version):
            raise ValueError("Sürüm doğrulanamadı.")
        dest=base/('engine-'+version)
        if not dest.exists(): os.rename(d,dest)
        tmp=base/'version.tmp'
        tmp.write_text(version)
        tmp.replace(base/'version')
        send('updated',version)

def load():
    entry=base/'version'
    root=here/'engine'
    if entry.exists():
        ver=entry.read_text().strip()
        candidate=base/('engine-'+ver)
        if re.fullmatch(r'[0-9.]+',ver) and (candidate/'yt_dlp').is_dir(): root=candidate
    sys.path.insert(0,str(root))
    import yt_dlp
    return yt_dlp

class Logger:
    def debug(self,msg): pass
    def warning(self,msg): pass
    def error(self,msg): pass

def media_streams(file):
    return json.loads(subprocess.check_output([tools+'/ffprobe','-v','error','-show_entries',
        'stream=codec_type,codec_name,width,height,bit_rate,sample_rate','-of','json',str(file)]))['streams']

def video_options(limit):
    return dict(format='bv*+ba/b',merge_output_format='mp4/mkv',
                format_sort=[f'res:{limit}' if limit else 'res','fps','vcodec:h264','acodec:aac'],
                format_sort_force=True)

def stream_size(stream,seconds):
    byte_count=stream.get('filesize') or stream.get('filesize_approx')
    if byte_count: return byte_count/1e6
    return (stream.get('tbr') or stream.get('vbr') or stream.get('abr') or 0)*seconds/8000

def estimate_video(selected,seconds,limit):
    tracks=selected.get('requested_formats') or [selected]
    v=next((f for f in tracks if f.get('vcodec')!='none'),None)
    if not v: return None
    a=next((f for f in tracks if f.get('acodec')!='none'),None)
    res=min(v.get('height') or v.get('width') or 0,v.get('width') or v.get('height') or 0)
    cap=min(limit,res) if limit else res
    size=stream_size(v,seconds)
    video=(v.get('vcodec') or '').lower()
    sound=(a.get('acodec') or '').lower() if a else ''
    transcode=(video and not video.startswith(('avc','h264'))) or cap!=res
    convert_audio=a and sound and not sound.startswith(('mp4a','aac'))
    if not transcode and size:
        if a and a is not v:
            size+=seconds*192/8000 if convert_audio else (stream_size(a,seconds) or seconds*128/8000)
        elif convert_audio:
            size+=seconds*(192-(a.get('abr') or 128))/8000
        return dict(mb=round(size,3),res=cap,rough=bool(convert_audio))
    if not seconds or not cap: return None
    # CRF output varies with motion and detail. Use the source rate when available.
    fps_factor=max(1,(v.get('fps') or 30)/30)**0.55
    nominal=4600*(cap/1080)**1.65*fps_factor
    source_rate=(v.get('vbr') or (size*8000/seconds if size else 0))
    if source_rate:
        ratio=1.65 if video.startswith(('av01','av1','vp9','vp09','hev','hvc','h265')) else 1.1
        rate=source_rate*ratio*(cap/res)**1.45
        nominal=min(nominal*2.5,max(nominal*0.18,rate))
    audio_rate=(192 if convert_audio else (a.get('abr') or 128)) if a else 0
    return dict(mb=round((nominal+audio_rate)*seconds/8000,3),res=cap,rough=True)

def build_preview(dl,info):
    live=bool(info.get('is_live'))
    seconds=0 if live else float(info.get('duration') or 0)
    formats=info.get('formats') or [info]
    video={}
    for limit in (0,360,480,720,1080,1440,2160):
        opts=video_options(limit)
        dl.params.update(opts)
        try:
            ordered=list(formats)
            dl.sort_formats({'formats':ordered,'_format_sort_fields':info.get('_format_sort_fields')})
            selected=dl._select_formats(ordered,dl.build_format_selector(opts['format']))
            result=estimate_video(selected[0],seconds,limit) if selected and not live else None
            if result: video[str(limit)]=result
        except (ValueError,KeyError,TypeError,IndexError,AttributeError):
            continue
    return dict(title=str(info.get('title') or 'Video')[:300],author=str(info.get('uploader') or info.get('channel') or '')[:120],
                seconds=seconds,live=live,video=video)

def preview(url):
    import base64
    u=urlsplit(url)
    if u.scheme not in ('http','https') or not u.hostname or u.username is not None:
        raise ValueError('Geçersiz bağlantı.')
    yt=load()
    opts=dict(noplaylist=True,playlistend=1,quiet=True,noprogress=True,logger=Logger(),cachedir=False,
              js_runtimes={'node':{'path':tools+'/node'}},ffmpeg_location=tools,
              skip_download=True,check_formats=False,ignore_no_formats_error=True,
              socket_timeout=10,extractor_retries=1,retries=1,format='bv*+ba/b')
    with yt.YoutubeDL(opts) as dl:
        info=dl.extract_info(url,download=False)
        while info and info.get('entries') is not None:
            info=next(iter(info['entries']),None)
        if not info: raise ValueError('Video bilgileri bulunamadı.')
        result=build_preview(dl,info)
        print(json.dumps(result),flush=True)
        thumbs=[t for t in info.get('thumbnails') or [] if t.get('url')]
        thumbs.sort(key=lambda t: abs((t.get('width') or 1000)-480))
        urls=[t['url'] for t in thumbs if (t.get('width') or 480)>=300][:2]+[info.get('thumbnail')]
        for image_url in dict.fromkeys(urls):
            if not image_url or not image_url.startswith(('https://','http://')): continue
            try:
                with dl.urlopen(image_url) as response:
                    data=response.read(4*1024*1024+1)
                if 100<len(data)<=4*1024*1024 and data[:2] in (b'\xff\xd8',b'RI',b'\x89P',b'GI',b'\x00\x00'):
                    send('cover',base64.b64encode(data).decode('ascii'))
                    break
            except Exception:
                continue

    if not result['video'] and not result['live'] and info.get('extractor_key')=='Youtube':
        with yt.YoutubeDL(dict(opts,ignore_no_formats_error=False)) as retry:
            again=retry.extract_info(url,download=False)
            if again and again.get('formats'):
                print(json.dumps(build_preview(retry,again)),flush=True)

def song_tags(info):
    artist=info.get('artist') or info.get('album_artist')
    title=info.get('track')
    full=(info.get('title') or '').strip()
    split=re.split(r'\s+[-–—]\s+',full,maxsplit=1)
    if not artist and len(split)==2 and 0<len(split[0])<90 and split[1]:
        artist=split[0]
        title=title or split[1]
    elif artist and len(split)==2 and split[0].casefold()==artist.casefold():
        title=title or split[1]
    artist=artist or info.get('creator') or info.get('channel') or info.get('uploader') or ''
    return (title or full).strip(),re.sub(r' - Topic$','',artist).strip(),info.get('album')

def album_art(dl,info):
    candidates=[info.get('thumbnail')]+[x.get('url') for x in reversed(info.get('thumbnails') or [])]
    urls=[s for s in dict.fromkeys(candidates) if s and s.startswith(('https://','http://'))]
    for url in urls[:4]:
        try:
            with dl.urlopen(url) as response:
                data=response.read(6*1024*1024+1)
            if not 100<len(data)<=6*1024*1024: continue
            if data[:2] not in (b'\xff\xd8',b'RI',b'\x89P',b'GI',b'\x00\x00'): continue
            jpg=subprocess.run([tools+'/ffmpeg','-v','error','-protocol_whitelist','pipe','-i','pipe:0',
                '-vf',"scale='min(1000,iw)':-2",'-frames:v','1','-c:v','mjpeg','-q:v','3','-f','image2pipe','pipe:1'],
                input=data,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=8,check=True).stdout
            if jpg.startswith(b'\xff\xd8'): return jpg
        except Exception:
            continue

def tag_mp3(src,info,jpg):
    from mutagen.id3 import ID3,ID3NoHeaderError,TIT2,TPE1,TALB,APIC
    try: tags=ID3(src)
    except ID3NoHeaderError: tags=ID3()
    title,artist,album=song_tags(info)
    for key,field,val in [('TIT2',TIT2,title),('TPE1',TPE1,artist),('TALB',TALB,album)]:
        if val: tags.setall(key,[field(encoding=3,text=[str(val)])])
    if jpg:
        tags.setall('APIC',[APIC(encoding=3,mime='image/jpeg',type=3,desc='Cover',data=jpg)])
    tags.save(src,v2_version=3)

def check_length(path,expected,*,video=False,final=False):
    # QuickTime includes the chapter track when measuring duration. ffprobe's
    # format.duration can be correct even when that track spans the whole set.
    probe=json.loads(subprocess.check_output([tools+'/ffprobe','-v','error','-show_entries',
        'format=duration:stream=codec_type,duration,start_time:chapter=end_time','-of','json',str(path)]))
    duration=float(probe['format']['duration'])
    if video:
        streams=probe.get('streams',[])
        picture=next((s for s in streams if s['codec_type']=='video'),None)
        if not picture:raise ValueError('Bu bağlantıda video bulunamadı.')
        if abs(float(picture.get('duration',duration))-expected)>0.7:
            raise ValueError('Görüntü süresi seçilen aralıkla uyuşmuyor.')
        if final and (probe.get('chapters') or any(
                float(s.get('start_time',0))+float(s.get('duration',0))>expected+0.7 for s in streams)):
            raise ValueError('Klipte seçilen aralığı aşan bir iz var.')
    if abs(duration-expected)>0.7: raise ValueError('Seçilen bölümün süresi doğrulanamadı.')

def clean_clip(source,destination):
    subprocess.run([tools+'/ffmpeg','-nostdin','-v','error','-i',str(source),
        '-map','0:v:0','-map','0:a:0?','-map_chapters','-1','-c','copy',
        '-movflags','+faststart',str(destination)],check=True)

def cut_range(info,first,last):
    if info.get('is_live'): raise ValueError('Canlı yayından bölüm seçilemez.')
    if info.get('duration') and last>info['duration']+0.5:
        raise ValueError('Bitiş zamanı video süresini aşıyor.')
    return [{'start_time':first,'end_time':last}]

def clock_label(t):
    return f'{t//3600:02d}-{t//60%60:02d}-{t%60:02d}'


def download(url,fmt,path,quality='0',start='0',end='0',partial=True):
    first,last=int(start),int(end)
    trim=bool(first or last)
    if trim and not 0<=first<last: raise ValueError("Başlangıç ve bitiş zamanını kontrol et.")
    u=urlsplit(url)
    if u.scheme not in ('http','https') or not u.hostname or u.username is not None:
        raise ValueError("Geçerli bir HTTP veya HTTPS bağlantısı gir.")
    if fmt not in ('mp3','mp4'): raise ValueError('Bilinmeyen biçim.')
    allowed={'mp3':('0','128','192','256','320'),'mp4':('0','360','480','720','1080','1440','2160')}
    if quality not in allowed[fmt]: raise ValueError('Kalite seçimini kontrol et.')
    limit=int(quality)
    folder=Path(path)
    folder.mkdir(parents=True,exist_ok=True)
    send('status','Bağlantı inceleniyor…')
    yt=load()
    tick_time=0
    title=''
    host=u.hostname.lower()
    direct=trim and partial and any(host==d or host.endswith('.'+d) for d in ('youtube.com','youtu.be'))
    local=trim and not direct
    def tick(v):
        nonlocal tick_time,title
        if v['status']!='downloading': return
        meta=v.get('info_dict') or {}
        name=meta.get('title')
        if name and title!=name:
            title=name
            send('title',title)
        if time.monotonic()-tick_time<0.22: return
        tick_time=time.monotonic()
        n=v.get('downloaded_bytes') or 0
        total=v.get('total_bytes') or v.get('total_bytes_estimate') or 0
        label='İndiriliyor'
        if fmt=='mp4':
            if meta.get('vcodec')=='none': label='Ses indiriliyor'
            elif meta.get('acodec')=='none': label='Video indiriliyor'
        if total: label+=f'  ·  %{min(100,int(100*n/total))}'
        if v.get('speed'): label+=f"  ·  {v['speed']/1048576:.1f} MB/sn"
        send('status',label,min(1,n/total) if total else -1)
    def post(v):
        if v.get('status')=='started': send('status','MP3 hazırlanıyor…' if fmt=='mp3' else 'Video hazırlanıyor…')
    with tempfile.TemporaryDirectory(prefix='.indirgec-',dir=folder) as d:
        opts=dict(noplaylist=True, playlistend=1, quiet=True, noprogress=True, logger=Logger(),
            cachedir=False, js_runtimes={'node':{'path':tools+'/node'}}, ffmpeg_location=tools,
            progress_hooks=[tick], postprocessor_hooks=[post], socket_timeout=22,
            retries=4,fragment_retries=4,skip_unavailable_fragments=False,
            paths={'home':d},outtmpl={'default':'%(title).155B [%(id).50B].%(ext)s'},
            postprocessors=[{'key':'FFmpegMetadata','add_chapters':not trim}])
        if fmt=='mp3':
            opts.update(format='ba/b',postprocessors=[{'key':'FFmpegExtractAudio','preferredcodec':'mp3','preferredquality':quality},{'key':'FFmpegMetadata','add_chapters':not trim}])
        else:
            opts.update(**video_options(limit))
        if trim:
            if direct:
                send('status','Seçilen bölüm indiriliyor…')
                opts.update(download_ranges=lambda info,dl:cut_range(info,first,last),
                    force_keyframes_at_cuts=fmt=='mp4',
                    external_downloader_args={'ffmpeg_o':['-c:v','libx264','-preset','fast','-crf','19','-c:a','aac','-b:a','192k']} if fmt=='mp4' else {})
            else:
                send('status','Kaynak indiriliyor, ardından kesilecek…')
                if fmt=='mp3': opts['postprocessors']=[]
        jpg=None
        try:
            with yt.YoutubeDL(opts) as dl:
                info=dl.extract_info(url,download=True)
                while info and info.get('entries') is not None: info=next(iter(info['entries']),None)
                if not info: raise ValueError("Medya bulunamadı.")
                files=[p for p in Path(d).iterdir() if p.is_file() and p.suffix not in ('.part','.ytdl')]
                if len(files)!=1: raise ValueError('Tek bir video veya şarkı bağlantısı gir.')
                src=files[0]
                if direct: check_length(src,last-first,video=fmt=='mp4')
                if local: cut_range(info,first,last)
                if fmt=='mp3':
                    send('status','Kapak ve sanatçı bilgileri hazırlanıyor…')
                    jpg=album_art(dl,info)
        except (yt.utils.DownloadError,ValueError,subprocess.CalledProcessError):
            if not direct: raise
            send('status','Bölüm doğrudan alınamadı, yerel kesim deneniyor…')
            return download(url,fmt,path,quality,start,end,False)
        suffix=f' ({clock_label(first)} – {clock_label(last)})' if trim else ''
        stem=src.stem+suffix
        if trim: send('title',str(info.get('title') or src.stem)+suffix)
        streams=media_streams(src)
        ffmpeg=[tools+'/ffmpeg','-nostdin','-v','error','-i',str(src)]
        if local:
            send('status','Seçilen bölüm kesiliyor…')
            ffmpeg=[tools+'/ffmpeg','-nostdin','-v','error','-ss',str(first),'-i',str(src),'-t',str(last-first)]
        if trim: ffmpeg+=['-map_chapters','-1']
        if fmt=='mp3':
            audio=next((a for a in streams if a['codec_type']=='audio'),None)
            if not audio: raise ValueError('Bu bağlantıda ses bulunamadı.')
            # Direct MP3 downloads can skip the extraction step.
            if local or (limit and abs(int(audio.get('bit_rate') or 0)-limit*1000)>1000):
                tmp=Path(d)/'converted.mp3'
                resample=['-ar','44100'] if int(audio['sample_rate'])<32000 else []
                rate_args=['-b:a',quality+'k'] if limit else ['-q:a','0']
                subprocess.run([*ffmpeg,'-map','0:a:0','-c:a','libmp3lame',*resample,*rate_args,str(tmp)],check=True)
                src=tmp
                audio=next(a for a in media_streams(src) if a['codec_type']=='audio')
            rate=round(int(audio.get('bit_rate') or 0)/1000)
            if rate: send('quality',f'{rate} kbps')
            tag_mp3(src,info,jpg)
        else:
            types={s['codec_type']:s.get('codec_name') for s in streams}
            video=next((s for s in streams if s['codec_type']=='video'),None)
            if not video: raise ValueError('Bu bağlantıda video bulunamadı.')
            width,height=video['width'],video['height']
            scale=limit and min(width,height)>limit
            if local or scale or src.suffix.lower()!='.mp4' or types['video']!='h264' or types.get('audio','aac')!='aac':
                send('status','MP4 biçimine dönüştürülüyor…')
                tmp=Path(d)/'converted.mp4'
                vc=['-c:v','copy'] if types['video']=='h264' and not scale and not local else ['-c:v','libx264','-preset','fast','-crf','19','-pix_fmt','yuv420p']
                if scale:
                    vc+=['-vf',f'scale=-2:{limit}' if width>=height else f'scale={limit}:-2']
                ac=['-c:a','copy'] if types.get('audio')=='aac' and not local else ['-c:a','aac','-b:a','192k']
                subprocess.run([*ffmpeg,'-map','0:v:0','-map','0:a:0?',*vc,*ac,'-movflags','+faststart',str(tmp)],check=True)
                tmp.replace(src)
                video=next(s for s in media_streams(src) if s['codec_type']=='video')
            elif trim:
                # Some sources already contain chapters before metadata tagging.
                tmp=Path(d)/'cleaned-clip.mp4'
                clean_clip(src,tmp)
                tmp.replace(src)
            send('quality',f"{video['width']} × {video['height']}")
        if not src.stat().st_size or (fmt=='mp3' and src.suffix.lower()!='.mp3'):
            raise ValueError("Dönüştürme tamamlanamadı.")
        if trim: check_length(src,last-first,video=fmt=='mp4',final=True)
        dest=folder/(stem+'.'+fmt)
        for i in range(1,10000):
            try:
                fd=os.open(dest,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o644)
                os.close(fd)
                try: src.replace(dest)
                except BaseException:
                    dest.unlink(missing_ok=True)
                    raise
                break
            except FileExistsError:
                dest=folder/f'{stem} ({i+1}).{fmt}'
        else: raise ValueError('Bu adla çok fazla dosya var.')
        send('done',dest,1)

def friendly(error):
    msg=str(error)
    low=msg.lower()
    if isinstance(error,PermissionError): return 'Klasöre erişilemiyor. Başka bir kayıt klasörü seç.'
    if 'no space left' in low: return 'Diskte yeterli boş alan yok.'
    if any(s in low for s in ('login','sign in','cookies','private video','private account','age-restricted')):
        return 'Site oturum açılmasını istiyor veya içerik gizli. Herkese açık bir bağlantı dene.'
    if 'unsupported url' in low: return 'Bu bağlantı desteklenmiyor. Doğrudan video bağlantısını dene.'
    if any(s in low for s in ('timed out','getaddrinfo','connection','network is unreachable','nodename')):
        return 'Bağlantı kurulamadı. İnterneti kontrol edip tekrar dene.'
    if 'video unavailable' in low: return 'Bu video şu anda kullanılamıyor.'
    if '403' in low or '429' in low: return 'Site indirmeyi şu anda reddediyor. Daha sonra tekrar dene.'
    if isinstance(error,subprocess.CalledProcessError): return 'Yardımcı araç işlemi tamamlayamadı.'
    return re.sub(r'https?://\S+','',msg.replace('ERROR: ',''))[:280] or 'İndirme tamamlanamadı.'

if __name__=='__main__':
    try:
        if sys.argv[1]=='update': update()
        elif sys.argv[1]=='preview': preview(sys.argv[2])
        elif sys.argv[1]=='version': send('version',load().version.__version__)
        else: download(*sys.argv[1:])
    except (KeyboardInterrupt,SystemExit): sys.exit(130)
    except Exception as err:
        send('error',friendly(err))
        sys.exit(1)
