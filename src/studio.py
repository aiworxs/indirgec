"""indirgec — local lyric transcription and export. All times in seconds."""
import json, sys, os, tempfile, subprocess, signal, re, math, wave, base64
from bisect import bisect_left
from difflib import SequenceMatcher
import unicodedata
from pathlib import Path
HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE/'engine'))
from PIL import Image, ImageDraw, ImageFont, ImageFilter
TOOLS=Path('/opt/homebrew/bin')
FONT=Path('/System/Library/Fonts/Supplemental')
FF=str(TOOLS/'ffmpeg')
MODEL=HERE/'ggml-large-v3-turbo-q5_0.bin'
active=None

def notify(kind,text='',progress=-1,**kwargs):
    print(json.dumps(dict(kind=kind,text=text,progress=progress,**kwargs)),flush=True)

def stop(*_):
    if active and active.poll() is None:
        active.terminate()
        try: active.wait(timeout=2)
        except subprocess.TimeoutExpired: active.kill()
    raise SystemExit(130)

def run(args,progress=0,capture=False):
    global active
    lines=[]
    with tempfile.TemporaryFile() as logs:
        active=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=logs,text=True)
        for raw in active.stdout:
            if capture:lines.append(raw)
            if progress and raw.startswith('out_time_us='):
                try: n=float(raw.split('=')[1])/1e6
                except ValueError: continue
                notify('status','Video hazırlanıyor…',min(.99,n/progress))
        result=active.wait()
        active=None
        if result:
            logs.seek(0)
            err=logs.read().decode(errors='replace')
            if 'No space left' in err: raise ValueError('Diskte yeterli boş alan yok.')
            if 'matches no streams' in err: raise ValueError('Videoda ses bulunamadı.')
            if 'Permission denied' in err: raise ValueError('Dosyaya erişilemiyor. Klasör izinlerini kontrol et.')
            raise RuntimeError(err[-600:])
        return lines

def words(info,duration,repair=False):
    events=[]
    for line in info.get('transcription',[]):
        a,b=[line['offsets'][x]/1000 for x in ('from','to')]
        if a>=duration or b<=a: continue
        if re.fullmatch(r'[\[\(].*[\]\)]',line['text'].strip()): continue
        group=[]
        for token in line.get('tokens',[]):
            txt=token.get('text','')
            if not txt.strip() or txt.startswith('[_'):continue
            ts=token.get('t_dtw',-1)/100
            if not group or txt[0].isspace():group.append([txt.strip(),ts])
            else:group[-1][0]+=txt
        if not group: group=[[s,-1] for s in line['text'].split()]
        # Whisper sometimes packs a repeated line into the last few frames
        # although its word anchors are several seconds earlier.
        if len(group)>1 and b-a<.065*len(group):continue
        if repair:
            scores=[t['p'] for t in line.get('tokens',[]) if 'p' in t and
                    not t['text'].startswith('[_') and any(c.isalnum() for c in t['text'])]
            if scores and sum(scores)/len(scores)<.65:continue
        prev=None
        for j,(word,t) in enumerate(group):
            if not any(c.isalnum() for c in word):continue
            valid=a-.7<=t<=b+.6 and t>=0
            if valid and prev is not None and t>prev:
                start=t-min(.52,max(.06,(t-prev)*.6))
            elif valid and j==0: start=max(a,t-.40)
            else: start=a+(b-a)*j/max(1,len(group))
            prev=t
            if events:start=max(start,events[-1]['start']+.055)
            if start>=duration:continue
            if events:
                before=events[-1]
                before['end']=start if start-before['end']<.65 else min(start,before['end'])
            events.append(dict(start=round(start,3),end=round(min(duration,max(b,start+.08)),3),text=word))
    return normalize(events,duration)

def normalize(events,duration):
    # Only called on machine-generated cues, never on the user's edits.
    result=[]
    for i,cue in enumerate(events):
        start=cue['start']
        end=min(duration,cue['end'])
        if i+1<len(events):
            following=events[i+1]['start']
            end=min(end,following)
            if following-end<.12:end=following
        if end-start>2.5:
            end=start+min(1.25,.55+.07*len(cue['text']))
        if end-start>=.04:
            result.append(dict(cue,end=round(end,3)))
    return result

def gaps(cues,duration):
    if not cues:
        if duration>0:yield 0,duration
        return
    if cues[0]['start']>=4:yield 0,cues[0]['start']
    for i,cue in enumerate(cues):
        right=cues[i+1]['start'] if i+1<len(cues) else duration
        if right-cue['end']>=2 or (right-cue['start']>2.5 and cue['end']-cue['start']<=1.25):
            left=cue['end'] if cue['end']-cue['start']>1.25 else cue['start']+.3
            yield round(left,1),right

def windows(left,right,duration):
    # Include context on both sides. Fold a short tail into the last pass.
    limit=min(duration,right+1)
    start=max(0,min(left,round(limit-7.2,1)))
    i=0
    while True:
        at=round(start+i*4.65,1)
        end=limit if limit-at<=9 else at+7.2
        yield at,round(end-at,3)
        if end>=limit:break
        i+=1

def same_word(a,b):
    return (abs(a['start']-b['start'])<.35 and
            re.sub(r'\W','',a['text'].casefold())==re.sub(r'\W','',b['text'].casefold()))

def stitch(previous,current,seam):
    if not current:return previous
    if not previous:return current
    # Prefer a shared word near the middle of the overlap. Only compare
    # across passes, so consecutive repetitions within a phrase survive.
    matches=[]
    for i in reversed(range(len(previous))):
        if previous[i]['start']<current[0]['start']-.35:break
        for j,c in enumerate(current):
            if same_word(c,previous[i]) and (i==0 or previous[i-1]['start']+.04<c['start']):
                matches.append((abs(c['start']-seam),i,j))
    if matches:
        _,i,j=min(matches)
        return previous[:i]+current[j:]
    split=min(previous[-1]['start']+.1,max(seam,current[0]['start']-.1))
    return [c for c in previous if c['start']<split]+[c for c in current if c['start']>=split]

def audible(path):
    with wave.open(path,'rb') as voice:
        while pcm:=voice.readframes(16000):
            if any(abs(v)>32 for v in memoryview(pcm).cast('h')):return True
    return False

def soundtrack(d):
    path=d.get('audioPath')
    if not path:
        return d['path'],d['start']
    if not Path(path).is_file():raise ValueError('Seçilen ses dosyası bulunamadı. Yeniden seç.')
    offset=float(d.get('audioStart',0))
    if not math.isfinite(offset) or offset<0:raise ValueError('Ses başlangıcı geçersiz.')
    return path,offset

def lyric_tokens(text):
    # Drop standalone section labels and LRC timestamps, not sung repetitions.
    tokens=[]
    for line in text.splitlines():
        line=re.sub(r'^\s*(?:\[[^\]]+\]\s*)+', '',line)
        for word in line.split():
            if any(c.isalnum() for c in word):tokens.append(word)
            elif tokens and word not in ('♪','♫','-','–','—'):tokens[-1]+=word
    if not tokens:raise ValueError('Önce klipte söylenen sözleri yapıştır.')
    if any(len(w)>100 for w in tokens):raise ValueError('Çok uzun bir kelime var. Boşlukları kontrol et.')
    return tokens

def timed_lyrics(tokens,starts,ends,length):
    # Keep even a repeated word editable; never let a cue run into a long break.
    if len(tokens)*.06>length:raise ValueError('Bu süre için çok fazla kelime var. Yalnızca seçili bölümün sözlerini yapıştır.')
    result=[]
    for i,word in enumerate(tokens):
        lo=result[-1]['start']+.06 if result else 0
        start=round(max(lo,min(starts[i],length-.06*(len(tokens)-i))),3)
        if result:
            prev=result[-1]
            if prev['end']>=start-.12:prev['end']=start
        end=min(length,max(start+.06,ends[i]))
        if end-start>2.5:end=start+min(1.25,.55+.07*len(word))
        result.append(dict(text=word,start=start,end=round(end,3)))
    return result

def forced_lyrics(tokens,wav,length,language,folder):
    # The local decoder measures attention for the exact text. A single
    # Whisper context holds at most 30 seconds of audio.
    helper=HERE.parent/'MacOS'/'lyric-sync'
    if not helper.is_file() or length>30 or len(tokens)>215:return None
    pcm=folder/'song.pcm'
    script=folder/'words.txt'
    with wave.open(wav,'rb') as f:pcm.write_bytes(f.readframes(round(length*16000)))
    script.write_text('\n'.join(w.replace('’',"'") for w in tokens))
    try:
        rows=run([str(helper),str(MODEL),str(pcm),str(script),language,'gpu'],capture=True)
        marks=[int(x)/100 for x in rows]
    except (RuntimeError,OSError,ValueError):
        return None
    if len(marks)!=len(tokens) or any(t<0 or t>length+.02 for t in marks):return None
    # Collapsed anchors are common in dense repeated choruses. Use the
    # existing filtered pass for those instead of flashing a stack of words.
    if any(b-a<.035 for a,b in zip(marks,marks[1:])):return None
    starts=[max(0,marks[0]-.4)]
    for a,b in zip(marks,marks[1:]):
        starts.append(b-min(.52,max(.06,(b-a)*.6)))
    return timed_lyrics(tokens,starts,starts[1:]+[marks[-1]+.48],length)

def lyric_key(word):
    return ''.join(c for c in unicodedata.normalize('NFKD',word.casefold()) if c.isalnum()).replace('ı','i')

def song_section(tokens,cues):
    """Local sequence alignment. Only words inside the sung span may be timed."""
    song=[lyric_key(w) for w in tokens]
    clip=[lyric_key(c['text']) for c in cues]
    failure='Çalan bölüm bulunamadı. Dili kontrol et veya “Klip sözleri” ile duyduğun kısmı yapıştır.'
    if min(len(song),len(clip))<3:raise ValueError(failure)
    if len(song)*len(clip)>16000000:
        raise ValueError('Bu metin çok uzun. Kes ile daha kısa bir bölüm seç.')

    # Smith-Waterman with free ends, so neither the first nor the last
    # heard word needs to coincide with a lyric line boundary.
    width=len(clip)+1
    path=bytearray(width*(len(song)+1))
    previous=[0]*width
    peaks=[]
    for i,w in enumerate(song,1):
        row=[0]*width
        for j,v in enumerate(clip,1):
            if w==v:reward=5 if len(w)>2 else 3
            elif min(len(w),len(v))>=4 and abs(len(w)-len(v))<=2 and (w.startswith(v) or v.startswith(w)):
                # A contraction or suffix may have been heard as a separate word.
                reward=2
            elif len(w)>=5 and len(v)==len(w) and w[0]==v[0] and sum(x!=y for x,y in zip(w,v))==1:
                reward=2
            else:reward=-3
            diagonal=previous[j-1]+reward
            skip_audio=row[j-1]-3
            skip_text=previous[j]-4
            score=max(0,diagonal,skip_audio,skip_text)
            row[j]=score
            if score:
                path[i*width+j]=1 if score==diagonal else 2 if score==skip_audio else 3
        best=max(row)
        if best:peaks.append((best,i,row.index(best)))
        previous=row
    if not peaks:raise ValueError(failure)

    def span(end,stop):
        i,j=end,stop
        hits=0
        while (step:=path[i*width+j]):
            if step==1 and song[i-1]==clip[j-1]:hits+=1
            if step!=2:i-=1
            if step!=3:j-=1
        return i,j,hits

    score,end,stop=max(peaks,key=lambda p:p[0])
    start,first,hits=span(end,stop)
    size=end-start
    if (hits<3 or hits<.48*max(size,stop-first) or hits<.32*len(clip)
            or stop-first<.55*len(clip) or score<11):
        raise ValueError(failure)
    # Identical repetitions are interchangeable. Distinct, equally plausible
    # passages should not overwrite the editor's current lyrics.
    for value,i,j in peaks:
        if value<score*.94 or start<i<=end:continue
        other,_,_=span(i,j)
        if (i<=start or other>=end) and song[other:i]!=song[start:end]:
            raise ValueError('Birden fazla bölüm benzer duyuluyor. “Klip sözleri” ile çalan kısmı yapıştır.')
    return tokens[start:end],cues[first:stop]

def anchored_lyrics(tokens,cues,length):
    # Long clips and unreliable alignments use time anchors from the
    # multi-pass transcript. Its spelling never reaches the final overlay.
    wanted=[lyric_key(t) for t in tokens]
    heard=[lyric_key(c['text']) for c in cues]
    if len(wanted)*len(heard)>16000000:
        raise ValueError('Bu metin çok uzun. Kes ile daha kısa bir bölüm seç.')
    matches=SequenceMatcher(None,wanted,heard,autojunk=False)
    if sum(m.size for m in matches.get_matching_blocks())<max(1,len(tokens)*.22):
        raise ValueError('Sözler sesle yeterince eşleşmedi. Dili ve seçili bölümü kontrol et.')
    starts,ends=[],[]
    for tag,i,j,a,b in matches.get_opcodes():
        if i==j:continue
        if j-i==b-a:
            starts.extend(c['start'] for c in cues[a:b])
            ends.extend(c['end'] for c in cues[a:b])
            continue
        # Allocate unmatched words only within the surrounding vocal phrase.
        if a<b:
            left,right=cues[a]['start'],cues[b-1]['end']
        else:
            right=cues[a]['start'] if a<len(cues) else length
            left=cues[a-1]['end'] if a else 0
            if right-left<.10*(j-i) and starts:
                left=starts[-1]+.06
            if not a:left=max(left,right-.45*(j-i))
            if a==len(cues):right=min(right,left+.45*(j-i))
        weights=[max(2,min(9,len(t))) for t in wanted[i:j]]
        unit=(right-left)/sum(weights)
        for weight in weights:
            starts.append(left)
            left+=weight*unit
            ends.append(left)
    return timed_lyrics(tokens,starts,ends,length)

def transcribe(d,folder):
    tokens=lyric_tokens(d.get('lyrics','')) if d.get('action')=='align' else None
    full_song=bool(tokens and d.get('fullSong'))
    audio,offset=soundtrack(d)
    notify('status','Eklenen ses hazırlanıyor…' if d.get('audioPath') else 'Ses ayrılıyor…')
    wav=str(folder/'audio.wav')
    run([FF,'-v','error','-nostdin','-ss',str(offset),'-i',audio,'-t',str(d['duration']),'-map','0:a:0','-vn','-ar','16000','-ac','1','-c:a','pcm_s16le',wav])
    with wave.open(wav,'rb') as track:
        length=min(d['duration'],track.getnframes()/track.getframerate())
    if length<=0 or not audible(wav):raise ValueError('Seçilen bölümde ses yok.')
    if tokens and not full_song:
        if len(tokens)>max(3,8*length):raise ValueError('Yalnızca seçili bölümde söylenen sözleri yapıştır.')
        notify('status','Yapıştırdığın sözler sesle eşleştiriliyor…')
        aligned=forced_lyrics(tokens,wav,length,d['language'],folder)
        if aligned:
            notify('words',items=aligned)
            return
    cpu=[]
    def recognize(source,language):
        out=source+'.result'
        opts=[str(TOOLS/'whisper-cli'),'-m',str(MODEL),'-f',source,'-l',language,
              '-dtw','large.v3.turbo','-nfa','-ojf','-of',out,'-np','-t','6','-bs','3','-bo','3']
        try: run(opts+cpu)
        except RuntimeError:
            if cpu:raise
            notify('status','İşlemciyle tekrar deneniyor…')
            cpu.append('-ng')
            run(opts+cpu)
        path=Path(out+'.json')
        data=json.loads(path.read_text())
        path.unlink()
        return data

    notify('status','Şarkıda çalan bölüm aranıyor…' if full_song else
           'Vokal zamanları kontrol ediliyor…' if tokens else 'Sözler ve zamanlar çıkarılıyor…')
    initial=recognize(wav,d['language'])
    result=words(initial,length)
    language=d['language']
    if language=='auto' and result:
        language=initial.get('result',{}).get('language') or language
    # Keep the first pass intact where its timing is plausible. Filter only
    # temporary mono excerpts, so neither preview nor export audio is changed.
    regions=[(left,right,list(windows(left,right,length))) for left,right in gaps(result,length)]
    total=sum(len(parts) for _,_,parts in regions)
    completed=0
    extra=[]
    starts=[c['start'] for c in result]
    clip=str(folder/'voice.wav')
    for left,right,parts in regions:
        recovered=[]
        previous_end=left
        for at,size in parts:
            notify('status',f'Vokal filtreleniyor ve sözler aranıyor…  {completed+1}/{total}',.35+.6*completed/total)
            run([FF,'-v','error','-nostdin','-y','-ss',str(at),'-i',wav,'-t',str(size),
                 '-af','highpass=f=180,lowpass=f=5000',clip])
            if audible(clip):
                found=words(recognize(clip,language),size,repair=True)
                for cue in found:
                    for k in ('start','end'):cue[k]=round(at+cue[k],3)
                found=[c for c in found if left<=c['start']<right-.1]
                recovered=stitch(recovered,found,(previous_end+at)/2)
            previous_end=at+size
            completed+=1
        index=bisect_left(starts,left)
        neighbors=result[max(0,index-1):index+1]
        extra.extend(c for c in recovered if not any(same_word(c,base) for base in neighbors))
    notify('status','Kelime süreleri düzeltiliyor…',.98)
    result=normalize(sorted(result+extra,key=lambda c:c['start']),length)
    if not result:raise ValueError('Belirgin bir vokal bulunamadı. Dili seçip tekrar dene veya sözleri elle ekle.')
    if full_song:
        notify('status','Çalan bölüm sözlerle eşleştiriliyor…',.99)
        tokens,result=song_section(tokens,result)
    if tokens:result=anchored_lyrics(tokens,result,length)
    notify('words',f'Çalan bölüm bulundu · {len(result)} kelime' if full_song else '',items=result)

def graphic(target,text,w,h,style,scale=1):
    title=style=='title'
    file={'title':'Arial Bold.ttf','italic':'Arial Bold Italic.ttf','white':'Impact.ttf','ice':'Impact.ttf','difference':'Impact.ttf'}[style]
    size=int(w*(.042 if title else (.105 if style=='italic' else .19)*scale))
    mask=Image.new('L',(w,h))
    if not text.strip():
        if style=='difference': mask.save(target,compress_level=2)
        else: Image.new('RGBA',(w,h)).save(target,compress_level=2)
        return
    draw=ImageDraw.Draw(mask)
    text=text.strip()[:180]
    while True:
        font=ImageFont.truetype(str(FONT/file),max(6,size))
        box=draw.multiline_textbbox((0,0),text,font=font,align='center',spacing=4)
        tw,th=box[2]-box[0],box[3]-box[1]
        adjust=min(1,w*.90/max(tw,1),h*.86/max(th,1))
        if adjust>=1 or size<=6:break
        size=int(size*adjust*.99)
    draw.multiline_text(((w-tw)/2-box[0],(h-th)/2-box[1]),text,fill=255,font=font,align='center',spacing=4)
    if style=='difference':
        mask.save(target,compress_level=2)
        return
    out=Image.new('RGBA',(w,h))
    shadow=Image.new('RGBA',(w,h))
    shadow.putalpha(mask.filter(ImageFilter.GaussianBlur(max(1,w*.005))))
    out.alpha_composite(shadow,(0,int(w*.004)))
    fg=Image.new('RGBA',(w,h),'white')
    if style=='ice':
        ramp=Image.new('RGB',(1,h))
        for y in range(h):
            f=max(0,min(1,(y-h/2)/max(th,1)+.5))
            t=min(1,f*1.36)
            ramp.putpixel((0,y),(round(88+167*t),round(168+87*t),round(244+11*t)))
        fg=ramp.resize((w,h)).convert('RGBA')
    fg.putalpha(mask)
    out.alpha_composite(fg)
    out.save(target,compress_level=2)

def timeline(d,folder,w,h):
    length=d['duration']
    parts=[]
    def add(at,txt):
        if at>=length:return
        at=round(max(0,at),3)
        if parts and at-parts[-1][0]<.016:parts.pop()
        parts.append((at,txt))
    add(0,'')
    cues=sorted(d['items'],key=lambda x:x['start'])
    for idx,c in enumerate(cues):
        start=max(0,c['start'])
        end=min(length,c['end'],cues[idx+1]['start'] if idx+1<len(cues) else length)
        if end<=start:continue
        add(start,c['text'])
        add(end,'')
    mapping={}
    lines=['ffconcat version 1.0']
    for j,(at,txt) in enumerate(parts):
        if txt not in mapping:
            name='w%05d.png'%len(mapping)
            graphic(folder/name,txt,w,h,d['style'],d['scale'])
            mapping[txt]=name
        next_at=parts[j+1][0] if j+1<len(parts) else length
        lines+=['file '+mapping[txt],'option framerate 1000','duration %.6f'%(next_at-at)]
    lines+=['file '+mapping[parts[-1][1]],'option framerate 1000']
    (folder/'line.txt').write_text('\n'.join(lines)+'\n')

def render(d,folder):
    notify('status','Yazılar hazırlanıyor…',0)
    w,h=d['width'],d['height']
    mode=d['mode']
    vh=round(min(h,w*5/6)/2)*2 if mode=='stage' else h
    fit='decrease' if mode=='fit' else 'increase'
    final=f'pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:black'
    video=f'[0:v:0]scale={w}:{vh}:force_original_aspect_ratio={fit}:force_divisible_by=2:flags=lanczos:reset_sar=1'
    if mode!='fit': video+=f',crop={w}:{vh}'
    filters=[video+','+final+',setsar=1[base]']
    source='base'
    args=[FF,'-nostdin','-v','error','-progress','pipe:1','-ss',str(d['start']),'-i',d['path']]
    layer=1
    audio_map='0:a:0?'
    if d.get('audioPath'):
        audio,offset=soundtrack(d)
        args+=['-ss',str(offset),'-i',audio]
        layer+=1
        # Select only the replacement stream, never the original soundtrack or cover image.
        filters.append("[1:a:0]asetpts=PTS-STARTPTS,apad,atrim=duration="+str(d['duration'])+"[music]")
        audio_map='[music]'
    if d['heading'].strip():
        if d.get('titlePNG'):
            (folder/'title.png').write_bytes(base64.b64decode(d['titlePNG'],validate=True))
            x,y=int(d['titleX']),int(d['titleY'])
        else:
            hh=round(min(w*.14,h*.18)/2)*2
            graphic(folder/'title.png',d['heading'],w,hh,'title')
            x,y=0,round(max(.115*h,(h-vh)/2-.085*w)-hh/2)
        args+=['-i',str(folder/'title.png')]
        filters.append(f'[{source}][{layer}:v]overlay={x}:{y}:repeatlast=1[title]')
        source='title'
        layer+=1
    if d['items']:
        lyh=round(min(w*.32,h*.55)/2)*2
        timeline(d,folder,w,lyh)
        args+=['-f','concat','-safe','0','-i',str(folder/'line.txt')]
        y=round(d['position']*h-lyh/2)
        if d['style']=='difference':
            # White difference in limited-range YUV: reflect each plane around its midpoint.
            # Invert only the band behind the word. The mask keeps glyph edges antialiased.
            y=2*round(y/2)
            top=max(0,y)
            band=min(h,y+lyh)-top
            filters.extend([
                f'[{source}]format=yuv420p,split=2[scene][under]',
                f'[under]crop={w}:{band}:0:{top},lutyuv=y=251-val:u=256-val:v=256-val[negative]',
                f'[{layer}:v]format=gray,crop={w}:{band}:0:{top-y}[glyph]',
                '[negative][glyph]alphamerge=repeatlast=1[dynamic]',
                f'[scene][dynamic]overlay=0:{top}:repeatlast=1[lyrics]'])
        else:
            filters.append(f'[{source}][{layer}:v]overlay=0:{y}:repeatlast=1[lyrics]')
        source='lyrics'
    target=Path(d['output'])
    if target.resolve() in (Path(d['path']).resolve(), Path(soundtrack(d)[0]).resolve()):raise ValueError('Kaynağı korumak için farklı bir dosya adı seç.')
    with tempfile.TemporaryDirectory(prefix='.indirgec-',dir=target.parent) as temp:
        tmp=Path(temp)/'export.mp4'
        args+=['-filter_complex',';'.join(filters),'-map',f'[{source}]','-map',audio_map,'-map_chapters','-1','-t',str(d['duration']),
               '-fps_mode','vfr','-c:v','libx264','-preset','fast','-crf','16','-pix_fmt','yuv420p',
               '-c:a','aac','-b:a','256k','-movflags','+faststart',str(tmp)]
        run(args,d['duration'])
        if not tmp.exists() or tmp.stat().st_size<1024:raise ValueError('Boş çıktı oluştu. Zaman aralığını kontrol et.')
        tmp.replace(target)
    notify('done',str(target),1)

if __name__=='__main__':
    signal.signal(signal.SIGTERM,stop)
    signal.signal(signal.SIGINT,stop)
    try:
        cfg=json.loads(Path(sys.argv[1]).read_text())
        with tempfile.TemporaryDirectory(prefix='indirgec-edit-') as td:
            (transcribe if cfg['action'] in ('lyrics','align') else render)(cfg,Path(td))
    except (Exception,OSError) as exc:
        print(str(exc),file=sys.stderr)
        notify('error',str(exc) if isinstance(exc,ValueError) else 'İşlem tamamlanamadı. Dosyayı, ses kanalını ve kayıt konumunu kontrol et.')
        sys.exit(1)
