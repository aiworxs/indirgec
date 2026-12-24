import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

struct Cue: Codable,Identifiable {
    var id=UUID()
    var start:Double
    var end:Double
    var text:String
    enum CodingKeys:String,CodingKey {case start,end,text}
}
struct StudioEvent:Decodable {
    var kind:String
    var text:String
    var progress:Double
    var items:[Cue]?
}
func timeText(_ n:Double)->String {
    let v=Int((max(0,n)*100).rounded())
    return stamp(v/100)+String(format:".%02d",v%100)
}
func readTime(_ s:String)->Double? {
    let parts=s.replacingOccurrences(of:",",with:".").split(separator:".",omittingEmptySubsequences:false)
    guard parts.count>0,parts.count<=2,let t=parseStamp(String(parts[0])) else{return nil}
    if parts.count==1 {return Double(t)}
    guard parts[1].count<=3,parts[1].allSatisfy({$0.isNumber}),let f=Double("0."+parts[1]) else{return nil}
    return Double(t)+f
}
final class Studio:ObservableObject {
    let player=AVPlayer()
    @Published private(set) var audioFile:URL?
    @Published private(set) var audioStart=0.0
    @Published private(set) var audioTotal=0.0
    private var originalWords=[Cue]()
    private var originalStart=0.0
    var audioRemaining:Double {max(0,audioTotal-audioStart)}
    var fitLength:Double {min(total,audioRemaining)}
    var lastStart:Double {max(0,total-duration)}
    // Scrub the source silently, and only rebuild the mixed track on release.
    private let sourcePreview=AVPlayer()
    @Published private(set) var slidingFrom:Double?
    var previewPlayer:AVPlayer {slidingFrom == nil ? player:sourcePreview}
    var shownStart:Double {slidingFrom ?? from}
    func slide(to value:Double) {
        guard let url=file,audioFile != nil,!running,value.isFinite else{return}
        if slidingFrom==nil {
            pause()
            sourcePreview.isMuted=true
            sourcePreview.replaceCurrentItem(with:AVPlayerItem(url:url))
        }
        let start=min(lastStart,max(0,value))
        slidingFrom=start
        let point=CMTime(seconds:start+min(time,max(0,duration-0.04)),preferredTimescale:60000)
        sourcePreview.seek(to:point,toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func finishSlide(commit:Bool=true) {
        guard let start=slidingFrom else{return}
        slidingFrom=nil
        sourcePreview.replaceCurrentItem(with:nil)
        if commit {moveVideo(to:start)}
    }
    func moveVideo(to value:Double) {
        guard audioFile != nil,!running,value.isFinite else{return}
        let start=min(lastStart,max(0,value))
        guard abs(start-from)>0.00001 else{return}
        range(start,start+duration,keepTime:true)
    }
    func fitAudio(){
        guard audioFile != nil,!running,fitLength>=0.1 else{return}
        let start=min(from,total-fitLength)
        range(start,start+fitLength)
    }
    var previewOrigin:Double {audioFile==nil ? from:0}
    func chooseAudio(){
        guard !running,file != nil else{return}
        pause()
        let p=NSOpenPanel()
        p.allowedContentTypes=[.audio,.mp3,.wav,.aiff,.mpeg4Audio]
        p.prompt="Sesi ekle"
        if p.runModal() == .OK,let url=p.url {setAudio(url)}
    }
    func confirmAudioChange()->Bool {
        if cues.isEmpty {return true}
        let alert=NSAlert()
        alert.messageText="Ses kaynağı değişsin mi?"
        alert.informativeText = audioFile==nil
            ? "Yeni ses için sözleri tekrar çıkarabilirsin. Video sesine dönünce mevcut sözler geri gelir."
            : "Eklediğin sese ait kelimeler ve zamanlamalar temizlenecek."
        alert.addButton(withTitle:"Değiştir");alert.addButton(withTitle:"Vazgeç")
        return alert.runModal() == .alertFirstButtonReturn
    }
    private func mix(_ audio:URL,offset:Double,clipFrom:Double,clipTo:Double)throws->(AVPlayerItem,Double) {
        guard let url=file else{throw CocoaError(.fileReadUnknown)}
        let video=AVURLAsset(url:url)
        let music=AVURLAsset(url:audio,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        let composition=AVMutableComposition()
        guard let v=video.tracks(withMediaType:.video).first,
              let a=music.tracks(withMediaType:.audio).first,
              let movie=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid),
              let track=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let available=a.timeRange.duration.seconds
        guard available.isFinite,offset>=0,offset+0.04<available,clipFrom>=0,clipTo>clipFrom else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func at(_ t:Double)->CMTime {CMTime(seconds:t,preferredTimescale:60000)}
        let window=CMTimeRange(start:at(clipFrom),end:at(clipTo))
        let visible=CMTimeRangeGetIntersection(window,otherRange:v.timeRange)
        guard visible.duration.seconds>0 else{throw CocoaError(.fileReadCorruptFile)}
        try movie.insertTimeRange(visible,of:v,at:CMTimeSubtract(visible.start,window.start))
        movie.preferredTransform=v.preferredTransform
        let start=CMTimeAdd(a.timeRange.start,at(offset))
        let duration=CMTimeMinimum(window.duration,CMTimeSubtract(a.timeRange.end,start))
        try track.insertTimeRange(CMTimeRange(start:start,duration:duration),of:a,at:.zero)
        return (AVPlayerItem(asset:composition),available)
    }
    func setAudio(_ url:URL,offset:Double=0){
        guard file != nil,!running,url.isFileURL else{return}
        if audioFile==url && abs(offset-audioStart)<0.001 {return}
        pause()
        do {
            let (item,length)=try mix(url,offset:offset,clipFrom:from,clipTo:until)
            guard confirmAudioChange() else{return}
            if audioFile==nil {originalWords=cues;originalStart=from}
            cues=[];audioFile=url;audioTotal=length;audioStart=offset;matchNotice=""
            output=nil;problem="";state=""
            player.replaceCurrentItem(with:item)
            seek(0)
        } catch {problem="Ses açılamadı. MP3, M4A veya WAV dosyası dene."}
    }
    func removeAudio(){
        guard let url=file,audioFile != nil,!running else{return}
        pause()
        guard confirmAudioChange() else{return}
        audioFile=nil;audioStart=0;audioTotal=0
        cues=clipped(originalWords,shift:originalStart-from,length:duration)
        originalWords=[];matchNotice=""
        problem="";state="";output=nil
        player.replaceCurrentItem(with:AVPlayerItem(url:url))
        seek(0)
    }

    private var observer:Any?
    @Published var file:URL?
    @Published var total=0.0
    @Published var from=0.0
    @Published var until=0.0
    @Published var time=0.0
    @Published var playing=false
    @Published var cues=[Cue]()
    @Published var lyricDraft=""
    @Published var fullSong=false
    @Published var matchNotice=""
    @Published var heading=""
    @Published var savedHooks=UserDefaults.standard.stringArray(forKey:"savedHooks") ?? [] {
        didSet {UserDefaults.standard.set(savedHooks,forKey:"savedHooks")}
    }
    @Published var hookSize=1.0
    @Published var hookX=0.5
    @Published var hookY:Double?
    private var cachedTitle:HookImage?
    func resetHook(){hookSize=1;hookX=0.5;hookY=nil;cachedTitle=nil}
    var titleY:Double {
        if let y=hookY {return y}
        let (w,h)=dimensions
        let ratio=Double(w)/Double(h)
        return layout=="stage" ? max(0.115,(1-ratio*5/6)/2-0.085*ratio):0.115
    }
    var titleImage:HookImage? {
        guard !heading.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return nil}
        let (w,h)=dimensions
        if let t=cachedTitle,t.width==w,t.height==h,t.text==heading,t.scale==hookSize {return t}
        cachedTitle=HookImage(heading,width:w,height:h,scale:hookSize)
        return cachedTitle
    }
    @Published var layout="stage"
    @Published var ratio="9:16"
    @Published var quality=1080
    @Published var scale=1.0
    @Published var position=0.50
    @Published var style="ice"
    @Published var language="auto"
    @Published var state=""
    @Published var problem=""
    @Published var progress = -1.0
    @Published var running=false
    @Published var output:URL?
    private var process:Process?
    private var token=UUID()
    var duration:Double {until-from}
    var dimensions:(Int,Int) {
        switch ratio {
        case "4:5":return (quality,quality*5/4)
        case "1:1":return (quality,quality)
        case "16:9":return (quality*16/9,quality)
        default:return (quality,quality*16/9)
        }
    }
    var current:Cue? {cues.last{$0.start<=time && time<$0.end}}
    init(){
        observer=player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:30),queue:.main){ [weak self] t in
            guard let s=self,s.playing,t.seconds.isFinite else{return}
            s.time=max(0,min(s.duration,t.seconds-s.previewOrigin))
            if t.seconds>=s.previewOrigin+s.duration-0.025 || (s.player.rate==0 && t.seconds>=s.previewOrigin+s.duration-0.12){
                s.pause();s.seek(0)
            }
        }
    }
    func pause(){playing=false;player.pause()}
    func seek(_ v:Double){
        time=max(0,min(duration,v))
        player.seek(to:CMTime(seconds:time+previewOrigin,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func toggle(){
        if playing {pause();return}
        if time>=duration-0.05 {seek(0)}
        playing=true;player.play()
    }
    func choose(){
        guard !running else{return}
        let p=NSOpenPanel()
        p.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie]
        p.prompt="Videoyu aç"
        if p.runModal() == .OK,let url=p.url {load(url)}
    }
    func closeProject(){
        guard !running else{return}
        finishSlide(commit:false)
        pause()
        token=UUID()
        player.replaceCurrentItem(with:nil)
        file=nil;audioFile=nil;audioStart=0;audioTotal=0
        total=0;from=0;until=0;time=0
        originalWords=[];cues=[];heading="";lyricDraft="";fullSong=false;matchNotice=""
        resetHook()
        layout="stage";ratio="9:16";quality=1080
        scale=1;position=0.5;style="ice";language="auto"
        state="";problem="";progress = -1;output=nil
    }
    func load(_ url:URL) {
        guard !running && url.isFileURL else{return}
        pause()
        let asset=AVURLAsset(url:url)
        guard asset.isPlayable,let picture=asset.tracks(withMediaType:.video).first else {
            problem="Video açılamadı. MP4 veya MOV dosyası seç."; return
        }
        // A chapter or text track can outlast the actual video by hours.
        let pictureEnd=picture.timeRange.end.seconds
        let n=pictureEnd.isFinite && pictureEnd>0 ? pictureEnd:asset.duration.seconds
        guard n.isFinite,n>=0.1 else {
            problem="Video açılamadı. MP4 veya MOV dosyası seç."; return
        }
        if !cues.isEmpty || !heading.isEmpty || audioFile != nil {
            let alert=NSAlert()
            alert.messageText="Yeni bir video açılsın mı?"
            alert.informativeText="Mevcut başlık, ses ve söz düzenlemeleri temizlenecek."
            alert.addButton(withTitle:"Videoyu aç");alert.addButton(withTitle:"Vazgeç")
            if alert.runModal() != .alertFirstButtonReturn {return}
        }
        audioFile=nil;audioTotal=0;audioStart=0;originalWords=[]
        fullSong=false;matchNotice=""
        file=url;total=n;from=0;until=min(30,n);time=0;cues=[];heading="";lyricDraft="";problem="";state="";output=nil
        resetHook()
        player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
    }
    private func clipped(_ words:[Cue],shift:Double,length:Double)->[Cue]{
        words.compactMap {word in
            var c=word
            c.start=max(0,word.start+shift)
            c.end=min(length,word.end+shift)
            return c.end-c.start>=0.035 ? c:nil
        }
    }
    func range(_ a:Double,_ b:Double,keepTime:Bool=false){
        let end=min(b,total)
        guard !running,file != nil,a.isFinite,b.isFinite,a>=0,end-a>=0.09999 else{return}
        let oldTime=time
        let length=end-a
        pause()
        if let audio=audioFile {
            do {
                let (item,_)=try mix(audio,offset:audioStart,clipFrom:a,clipTo:end)
                player.replaceCurrentItem(with:item)
            } catch {problem="Ses yeniden açılamadı. Ses dosyasını kontrol et.";return}
            // External lyrics are relative to audioStart, not the source picture.
            if length<duration-0.00001 {cues=clipped(cues,shift:0,length:length)}
        } else {
            cues=clipped(cues,shift:from-a,length:length)
        }
        from=a;until=end;seek(keepTime ? min(oldTime,max(0,length-0.04)):0)
        problem="";output=nil;matchNotice=""
    }
    func addWord(){
        pause()
        guard time<duration-0.04 else{return}
        var start=time
        if let i=cues.firstIndex(where:{abs($0.start-start)<0.04}) {start=cues[i].end}
        guard start<duration-0.04 else{problem="Yeni kelime için oynatma çubuğunu başka bir ana getir.";return}
        if let i=cues.lastIndex(where:{$0.start<start && $0.end>start}) {cues[i].end=start}
        let stop=min(start+1,duration,cues.first(where:{$0.start>start})?.start ?? duration)
        cues.append(Cue(start:start,end:stop,text:""));cues.sort{$0.start<$1.start}
    }
    func edit(_ id:UUID,_ a:Double,_ b:Double){
        guard let i=cues.firstIndex(where:{$0.id==id}) else{return}
        if i>0 && cues[i-1].end>a {cues[i-1].end=a}
        cues[i].start=a;cues[i].end=min(b,duration)
        pause();seek(a)
    }
    func transcription(){
        if !cues.isEmpty {
            let alert=NSAlert()
            alert.messageText="Sözler yeniden çıkarılsın mı?"
            alert.informativeText="İşlem başarılı olursa mevcut kelimeler ve zamanlar değişir."
            alert.addButton(withTitle:"Yenile");alert.addButton(withTitle:"Vazgeç")
            if alert.runModal() != .alertFirstButtonReturn {return}
        }
        start("lyrics",nil)
    }
    func export(){
        guard let file=file else{return}
        let p=NSSavePanel()
        p.allowedContentTypes=[.mpeg4Movie]
        p.nameFieldStringValue=String(file.deletingPathExtension().lastPathComponent.prefix(100))+" - indirgec.mp4"
        p.prompt="Dışa aktar"
        p.directoryURL=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
        if p.runModal() == .OK, let url=p.url {
            guard url.standardizedFileURL != file.standardizedFileURL else {problem="Kaynak dosya için farklı bir ad seç.";return}
            start("export",url)
        }
    }
    func start(_ action:String,_ dest:URL?){
        guard let url=file,!running else{return}
        pause()
        let (w,h)=dimensions
        var data:[String:Any]=["audioPath":audioFile?.path ?? "","audioStart":audioStart,"path":url.path,"start":from,"duration":duration,"width":w,"height":h,"mode":layout,
            "scale":scale,"position":position,"style":style,"language":language,"action":action,"output":dest?.path ?? "",
            "lyrics":action=="align" ? lyricDraft:"","fullSong":action=="align" && fullSong,
            "heading":heading,"items":cues.filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.map{["text":$0.text,"start":$0.start,"end":$0.end] as [String:Any]}]
        if action=="export",!heading.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            guard let title=titleImage,let png=title.bitmap.representation(using:.png,properties:[:]) else {
                problem="Başlık hazırlanamadı. Metni kontrol et.";return
            }
            let (x,y)=title.origin(x:hookX,y:titleY)
            data["titlePNG"]=png.base64EncodedString()
            data["titleX"]=x;data["titleY"]=y
        }
        let config=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
        let p=Process(),pipe=Pipe()
        let key=UUID();token=key
        problem="";state="Hazırlanıyor…";output=nil;progress = -1;matchNotice=""
        p.executableURL=URL(fileURLWithPath:python)
        p.arguments=["-I","-B",Bundle.main.resourceURL!.appendingPathComponent("studio.py").path,config.path]
        p.standardInput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice;p.standardOutput=pipe
        do {
            try JSONSerialization.data(withJSONObject:data).write(to:config,options:.atomic)
            try p.run()
        } catch {try? FileManager.default.removeItem(at:config);problem="Editör başlatılamadı.";state="";return}
        running=true;process=p
        DispatchQueue.global(qos:.userInitiated).async {
            let handle=pipe.fileHandleForReading
            var buffer=Data()
            while true {
                let bytes=handle.availableData
                if bytes.isEmpty {break}
                buffer.append(bytes)
                while let end=buffer.firstIndex(of:10) {
                    if let e=try? JSONDecoder().decode(StudioEvent.self,from:buffer[..<end]){
                        DispatchQueue.main.async {
                            guard self.token==key else{return}
                            switch e.kind{
                            case "words":self.cues=e.items ?? [];self.matchNotice=e.text;self.seek(0)
                            case "status":self.state=e.text;self.progress=e.progress
                            case "done":self.output=URL(fileURLWithPath:e.text)
                            case "error":self.problem=e.text
                            default:break
                            }
                        }
                    }
                    buffer.removeSubrange(...end)
                }
            }
            p.waitUntilExit()
            try? FileManager.default.removeItem(at:config)
            DispatchQueue.main.async {
                guard self.token==key else{return}
                if p.terminationStatus != 0 && self.problem.isEmpty {self.problem="İşlem tamamlanamadı. Kaynak videoyu kontrol et."}
                self.running=false;self.process=nil;self.state=""
            }
        }
    }
    func stop(){
        token=UUID()
        if let p=process,p.isRunning {p.terminate()}
        running=false;process=nil;state=""
    }
}
private struct DifferenceSettings:Equatable {
    var word:String
    var scale:Double
    var position:Double
    var layout:String
}
final class Screen:NSView {
    let screen=AVPlayerLayer()
    private let lettering=CALayer()
    fileprivate var settings=DifferenceSettings(word:"",scale:1,position:0.5,layout:"fit") {
        didSet {if oldValue != settings {needsLayout=true}}
    }
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=true
        layer?.backgroundColor=NSColor.black.cgColor
        layer?.addSublayer(screen)
        screen.masksToBounds=true
        lettering.compositingFilter="differenceBlendMode"
        layer?.addSublayer(lettering)
    }
    required init?(coder:NSCoder){fatalError()}
    private func glyphs(_ word:String,_ w:Int,_ h:Int)->CGImage? {
        guard !word.isEmpty,w>1,h>1,let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        let font=CTFontCreateWithName("Impact" as CFString,CGFloat(w)*0.19*settings.scale,nil)
        let value=NSAttributedString(string:word,attributes:[.font:font,.foregroundColor:NSColor.white])
        let line=CTLineCreateWithAttributedString(value)
        let box=CTLineGetBoundsWithOptions(line,[.useGlyphPathBounds])
        guard !box.isEmpty,box.width.isFinite,box.height.isFinite else{return nil}
        let fit=min(1,CGFloat(w)*0.90/box.width,CGFloat(h)*0.86/box.height)
        context.translateBy(x:CGFloat(w)/2,y:CGFloat(h)/2)
        context.scaleBy(x:fit,y:fit)
        context.textPosition=CGPoint(x:-box.midX,y:-box.midY)
        CTLineDraw(line,context)
        return context.makeImage()
    }
    override func layout(){
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        let w=bounds.width,h=bounds.height
        let vh=settings.layout=="stage" ? min(h,w*5/6):h
        screen.videoGravity=settings.layout=="fit" ? .resizeAspect:.resizeAspectFill
        screen.frame=CGRect(x:0,y:(h-vh)/2,width:w,height:vh)
        if settings.word.isEmpty {lettering.contents=nil;return}
        let band=min(w*0.32,h*0.55)
        let y=(isFlipped ? settings.position:1-settings.position)*h
        lettering.frame=CGRect(x:0,y:y-band/2,width:w,height:band)
        let factor=window?.backingScaleFactor ?? 2
        lettering.contentsScale=factor
        lettering.contents=glyphs(settings.word,Int((w*factor).rounded()),Int((band*factor).rounded()))
    }
}
struct Film:NSViewRepresentable {
    var player:AVPlayer
    var layout:String
    var word:String
    var scale:Double
    var position:Double
    func makeNSView(context:Context)->Screen {Screen(frame:.zero)}
    func updateNSView(_ view:Screen,context:Context) {
        if view.screen.player !== player {view.screen.player=player}
        view.settings=DifferenceSettings(word:word,scale:scale,position:position,layout:layout)
    }
}
struct LiveCanvas:View {
    @ObservedObject var studio:Studio
    var body:some View {
        GeometryReader {g in
            let w=g.size.width,h=g.size.height
            ZStack {
                Color.black
                Film(player:studio.previewPlayer,layout:studio.layout,
                    word:studio.style=="difference" ? (studio.current?.text.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""):"",
                    scale:studio.scale,position:studio.position).frame(width:w,height:h).clipped()
                if let title=studio.titleImage {
                    let (x,y)=title.origin(x:studio.hookX,y:studio.titleY)
                    let sx=w/Double(title.width),sy=h/Double(title.height)
                    let tw=Double(title.image.width)*sx,th=Double(title.image.height)*sy
                    Image(decorative:title.image,scale:1).resizable().interpolation(.high)
                        .frame(width:tw,height:th).position(x:Double(x)*sx+tw/2,y:Double(y)*sy+th/2)
                }
                if studio.style != "difference",let word=studio.current {
                    Text(word.text).font(.custom(studio.style=="italic" ? "Arial-BoldItalicMT":"Impact",size:w*(studio.style=="italic" ? 0.105:0.19)*studio.scale))
                        .lineLimit(1).minimumScaleFactor(0.06)
                        .foregroundStyle(LinearGradient(colors:studio.style=="ice" ? [Color(red:0.34,green:0.66,blue:0.96),.white,.white]:[.white,.white],startPoint:.top,endPoint:.bottom))
                        .shadow(color:.black.opacity(0.85),radius:w*0.005,y:w*0.004)
                        .frame(width:w*0.90,height:min(w*0.32,h*0.55)).position(x:w/2,y:h*studio.position)
                }
            }.frame(width:w,height:h).clipped()
        }.aspectRatio(Double(studio.dimensions.0)/Double(studio.dimensions.1),contentMode:.fit)
    }
}
struct TimePanel:View {
    @ObservedObject var studio:Studio
    let cue:UUID?
    @State var a:String
    @State var b:String
    @Environment(\.dismiss) var dismiss
    var allowed:Bool {
        guard let x=readTime(a),let y=readTime(b),x+0.035<y else{return false}
        if let id=cue,let i=studio.cues.firstIndex(where:{$0.id==id}){
            let minTime=i>0 ? studio.cues[i-1].start+0.035:0
            let maxTime=i+1<studio.cues.count ? studio.cues[i+1].start:studio.duration
            return x>=minTime && y<=maxTime+0.005
        }
        return y<=studio.total+0.005 && y-x>=0.1
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text(cue==nil ? "Video aralığı":"Kelime zamanı").font(.headline)
                Spacer()
                if cue==nil,let x=readTime(a),let y=readTime(b),allowed {
                    Text(timeText(y-x)).monospacedDigit().foregroundStyle(teal)
                }
            }
            HStack {
                VStack(alignment:.leading){Text("Başlangıç");TextField("0:00",text:$a).accessibilityLabel("Başlangıç")}
                VStack(alignment:.leading){Text("Bitiş");TextField("0:10",text:$b).accessibilityLabel("Bitiş")}
            }.textFieldStyle(.roundedBorder).monospacedDigit()
            if cue==nil {
                let total=studio.total
                let x=min(total,max(0,readTime(a) ?? studio.from))
                let y=min(total,max(0,readTime(b) ?? studio.until))
                HStack {
                    Text("Başlangıç").frame(width:65,alignment:.leading)
                    Slider(value:Binding(get:{x},set:{a=timeText(max(0,min(y-0.1,$0)))}),in:0...total)
                        .accessibilityLabel("Videonun başlangıcı")
                }
                HStack {
                    Text("Bitiş").frame(width:65,alignment:.leading)
                    Slider(value:Binding(get:{y},set:{b=timeText(min(total,max(x+0.1,$0)))}),in:0...total)
                        .accessibilityLabel("Videonun bitişi")
                }
            }
            if !allowed {Text("Süreyi ve komşu kelimeleri kontrol et.").foregroundStyle(.orange).font(.caption)}
            if cue==nil && !studio.cues.isEmpty {Text("Seçimin dışında kalan sözler kaldırılır.").font(.caption).foregroundStyle(.orange)}
            HStack {
                if cue==nil {Button("Tümü"){a="0:00";b=timeText(studio.total)}}
                Spacer()
                Button("Uygula"){
                    guard let x=readTime(a),let y=readTime(b) else{return}
                    if let id=cue {studio.edit(id,x,y)}
                    else if a != timeText(studio.from) || b != timeText(studio.until) {studio.range(x,y)}
                    dismiss()
                }.disabled(!allowed).keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width:cue==nil ? 330:280)
    }
}
struct WordLine:View {
    @ObservedObject var studio:Studio
    @Binding var cue:Cue
    @State var edit=false
    var body:some View{
        HStack(spacing:9){
            Button {studio.pause();studio.seek(cue.start+0.005)} label:{Image(systemName:"play.fill").font(.caption)}
            Button(timeText(cue.start)){studio.pause();edit=true}.monospacedDigit().foregroundStyle(teal).help("Zamanı düzenle")
                .popover(isPresented:$edit){TimePanel(studio:studio,cue:cue.id,a:timeText(cue.start),b:timeText(cue.end))}
            TextField("Kelime",text:$cue.text).textFieldStyle(.plain).onChange(of:cue.text){_,s in if s.count>100 {cue.text=String(s.prefix(100))}}
            Button {let id=cue.id;studio.cues.removeAll{$0.id==id}} label:{Image(systemName:"xmark").font(.caption).foregroundStyle(soft)}
        }.buttonStyle(.plain).padding(.horizontal,9).frame(height:30)
        .background(studio.current?.id==cue.id ? teal.opacity(0.11):ink,in:RoundedRectangle(cornerRadius:7))
    }
}
struct AudioOffsetPanel:View {
    @ObservedObject var studio:Studio
    @State var value:String
    @Environment(\.dismiss) var dismiss
    var valid:Bool {
        guard let t=readTime(value) else {return false}
        return t>=0 && t+0.04<studio.audioTotal
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Şarkının başlangıcı").font(.headline)
            Text(studio.audioFile?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(soft)
            HStack {
                TextField("0:00.00",text:$value).textFieldStyle(.roundedBorder).monospacedDigit().accessibilityLabel("Seste başlangıç")
                Text("/ "+timeText(studio.audioTotal)).monospacedDigit().foregroundStyle(soft)
            }
            Slider(value:Binding(get:{min(studio.audioTotal-0.05,max(0,readTime(value) ?? 0))},set:{value=timeText($0)}),in:0...max(0.01,studio.audioTotal-0.05))
            if valid,let t=readTime(value){
                Text("Kullanılan bölüm  ·  "+timeText(t)+" – "+timeText(min(studio.audioTotal,t+studio.duration))).foregroundStyle(teal)
                if studio.audioTotal-t<studio.duration-0.05 {
                    Text("Son "+timeText(studio.duration-studio.audioTotal+t)+" sessiz kalacak.").font(.caption).foregroundStyle(.orange)
                }
            } else {Text("Sesin süresi içinde bir başlangıç seç.").foregroundStyle(.orange)}
            HStack {
                Button("Başa al"){value="0:00.00"}
                Spacer()
                Button("Uygula"){
                    if let audio=studio.audioFile,let t=readTime(value),valid {
                        dismiss()
                        DispatchQueue.main.async{studio.setAudio(audio,offset:t)}
                    }
                }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(16).frame(width:310)
    }
}
private struct VideoPosition:View {
    @ObservedObject var studio:Studio
    @State private var dragging=false
    var body:some View {
        HStack(spacing:8) {
            Text("Görüntüyü kaydır").fontWeight(.medium)
            Button {studio.moveVideo(to:studio.from-0.1)} label:{
                Image(systemName:"chevron.left").frame(width:20,height:24)
            }.disabled(studio.from<0.00001).help("0,1 saniye geri")
            Slider(value:Binding(get:{studio.shownStart},set:{value in
                if dragging {studio.slide(to:value)} else {studio.moveVideo(to:value)}
            }),in:0...max(0.001,studio.lastStart),onEditingChanged:{editing in
                dragging=editing
                if !editing {studio.finishSlide()}
            }).controlSize(.small).accessibilityLabel("Videoda seçilen bölümün başlangıcı")
            Button {studio.moveVideo(to:studio.from+0.1)} label:{
                Image(systemName:"chevron.right").frame(width:20,height:24)
            }.disabled(studio.lastStart-studio.from<0.00001).help("0,1 saniye ileri")
            Text(timeText(studio.shownStart)+" – "+timeText(studio.shownStart+studio.duration))
                .monospacedDigit().foregroundStyle(teal).fixedSize()
        }.buttonStyle(.plain).font(.system(size:12))
         .help("Ses ve sözler sabit kalır. Seçili süreyi videonun istediğin yerine kaydır.")
         .onDisappear {studio.finishSlide(commit:false)}
    }
}
struct AudioStrip:View {
    @ObservedObject var studio:Studio
    @State private var showing=false
    var body:some View {
        VStack(spacing:0) {
        HStack(spacing:10) {
            if let track=studio.audioFile {
                Image(systemName:"music.note").foregroundStyle(teal)
                VStack(alignment:.leading,spacing:2) {
                    Text(track.lastPathComponent).lineLimit(1).truncationMode(.middle).help(track.path)
                    if studio.audioRemaining<studio.duration-0.05 {
                        Text("Video sesi kapalı · Son "+timeText(studio.duration-studio.audioRemaining)+" sessiz").font(.caption).foregroundStyle(.orange)
                    } else if abs(studio.audioRemaining-studio.duration)<0.01 {
                        Text("Sesle aynı süre · "+timeText(studio.duration)).font(.caption).foregroundStyle(teal)
                    } else {
                        Text("Video sesi kapalı · Sözler bu sesten çıkarılır").font(.caption).foregroundStyle(soft)
                    }
                }
                Spacer(minLength:0)
                if studio.audioRemaining<=studio.total+0.005 && studio.fitLength>=0.1 {
                    Button(action:studio.fitAudio) {
                        Label("Sese uydur",systemImage:"arrow.left.and.right")
                            .font(.system(size:12,weight:.semibold)).foregroundStyle(teal)
                            .padding(.horizontal,10).frame(height:28).background(teal.opacity(0.11),in:Capsule())
                    }.buttonStyle(.plain).fixedSize()
                        .help("Video süresini "+timeText(studio.fitLength)+" yap")
                        .disabled(abs(studio.duration-studio.fitLength)<0.00001)
                }
                Button {
                    studio.pause();showing=true
                } label:{
                    Label(timeText(studio.audioStart),systemImage:"scissors").monospacedDigit().foregroundStyle(teal)
                }.buttonStyle(.plain).help("Şarkının başlangıcını seç")
                .popover(isPresented:$showing){AudioOffsetPanel(studio:studio,value:timeText(studio.audioStart))}
                TinyButton(symbol:"arrow.triangle.2.circlepath",hint:"Sesi değiştir"){studio.chooseAudio()}
                TinyButton(symbol:"xmark",hint:"Video sesine dön"){studio.removeAudio()}
            } else {
                Image(systemName:"speaker.wave.2").foregroundStyle(soft)
                Text("Video sesi").foregroundStyle(soft)
                Spacer()
                Button(action:studio.chooseAudio){
                    Label("Ses ekle",systemImage:"music.note.list").fontWeight(.semibold).foregroundStyle(teal)
                        .padding(.horizontal,12).frame(height:28).background(teal.opacity(0.11),in:Capsule())
                }.buttonStyle(.plain).help("Videonun sesini seçtiğin müzikle değiştir")
            }
        }.frame(height:48)
        if studio.audioFile != nil && studio.lastStart>0.001 {
            VideoPosition(studio:studio).padding(.bottom,4)
            if let url=studio.file {ClipFrames(studio:studio,url:url).padding(.bottom,9)}
        }
        }.padding(.horizontal,14).background(panel,in:RoundedRectangle(cornerRadius:13))
    }
}

private struct LyricsSheet:View {
    @ObservedObject var studio:Studio
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused:Bool
    @State private var pasteError=false
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack {
                Text("Sözleri yapıştır").font(.title2.bold())
                Spacer()
                Button {
                    if let copy=NSPasteboard.general.string(forType:.string),
                       !copy.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        studio.lyricDraft=copy;pasteError=false;focused=true
                    } else {pasteError=true}
                } label:{Label("Panodan al",systemImage:"doc.on.clipboard")}
            }
            Picker("Metin",selection:$studio.fullSong){
                Text("Klip sözleri").tag(false)
                Text("Tüm şarkı").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Text(studio.fullSong
                ? "Şarkının tamamını yapıştır. Seçili seste çalan kısmı bulup yalnızca o kelimeleri zamanlayacağım."
                : "Yalnızca seçili bölümde söylenen sözleri sırayla yaz veya yapıştır. Nakarat tekrarlanıyorsa her tekrarı ekle.")
                .foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:6) {
                Image(systemName:"waveform").foregroundStyle(teal)
                Text(studio.audioFile?.lastPathComponent ?? "Video sesi").lineLimit(1).truncationMode(.middle)
                Spacer()
                let start=studio.audioFile==nil ? studio.from:studio.audioStart
                let span=studio.audioFile==nil ? studio.duration:min(studio.duration,studio.audioRemaining)
                Text(timeText(start)+" – "+timeText(start+span)).monospacedDigit()
            }.font(.caption).foregroundStyle(soft)
            TextEditor(text:$studio.lyricDraft).font(.system(size:15))
                .scrollContentBackground(.hidden).padding(10).frame(height:185)
                .background(ink,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(teal.opacity(0.35)))
                .focused($focused).accessibilityLabel("Şarkı sözleri")
                .onChange(of:studio.lyricDraft){_,_ in pasteError=false}
            if pasteError {Text("Panoda metin bulunamadı.").foregroundStyle(.orange)}
            else if !studio.cues.isEmpty {
                Text("Eşleştirme başarılı olursa mevcut sözler ve süreler değişir.").foregroundStyle(.orange).font(.caption)
            } else {
                Text("Kelimelerin zamanını daha sonra tek tek düzenleyebilirsin.").font(.caption).foregroundStyle(soft)
            }
            HStack {
                Text("\(studio.lyricDraft.split(whereSeparator: { $0.isWhitespace }).count) kelime").foregroundStyle(soft)
                Spacer()
                Button("Vazgeç"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(studio.fullSong ? "Çalan kısmı bul":"Sese eşleştir"){
                    dismiss()
                    studio.start("align",nil)
                }.buttonStyle(.borderedProminent).tint(teal).foregroundStyle(ink)
                 .disabled(studio.running || !studio.lyricDraft.contains(where: { $0.isLetter || $0.isNumber }))
            }
        }.padding(22).frame(width:466).background(panel).onAppear{focused=true}
    }
}

struct StudioView:View {
    @ObservedObject var studio:Studio
    @ObservedObject var store:Store
    @State var rangeEditor=false
    @State var showStyle=false
    @State private var showLyrics=false
    @State private var showHooks=false
    @State private var showTitleStyle=false
    @State private var closing=false
    @State var over=false
    var blank:some View{
        VStack(spacing:15){
            Spacer()
            Image(systemName:"film.stack").font(.system(size:36,weight:.medium)).foregroundStyle(teal)
            Text("Videona şarkı sözleri ekle").font(.system(size:23,weight:.bold))
            Text("Videoyu buraya sürükle veya Mac’inden seç.").foregroundStyle(soft)
            Button(action:studio.choose) {
                Label("Video seç",systemImage:"plus").fontWeight(.semibold).foregroundStyle(ink).padding(.horizontal,25).frame(height:40).background(teal,in:Capsule())
            }.buttonStyle(.plain)
            let recent=store.jobs.filter{$0.format=="mp4" && $0.state == .complete}
            if !recent.isEmpty {
                Text("Son indirmeler").font(.caption).foregroundStyle(soft).padding(.top,15)
                ForEach(recent.prefix(3)){j in
                    Button {studio.load(URL(fileURLWithPath:j.file))} label:{
                        Label(j.name,systemImage:"film").lineLimit(1).frame(maxWidth:440)
                    }.buttonStyle(.plain)
                }
            }
            if !studio.problem.isEmpty {Text(studio.problem).foregroundStyle(.orange)}
            Spacer()
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(panel,in:RoundedRectangle(cornerRadius:19))
    }
    var stage:some View{
        VStack(spacing:10) {
            LiveCanvas(studio:studio).frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:10){
                Button(action:studio.toggle){Image(systemName:studio.playing ? "pause.fill":"play.fill").frame(width:22,height:24)}.buttonStyle(.plain)
                Slider(value:Binding(get:{studio.time},set:{studio.pause();studio.seek($0)}),in:0...max(0.01,studio.duration)).controlSize(.small)
            }
            HStack {
                Text(timeText(studio.time)+" / "+timeText(studio.duration)).monospacedDigit().foregroundStyle(soft)
                Spacer()
                Button {studio.pause();rangeEditor=true} label:{Label("Kes",systemImage:"scissors").foregroundStyle(teal)}.buttonStyle(.plain)
                    .popover(isPresented:$rangeEditor){TimePanel(studio:studio,cue:nil,a:timeText(studio.from),b:timeText(studio.until))}
            }.font(.system(size:12))
        }.padding(12).frame(minWidth:225,maxWidth:.infinity).background(panel,in:RoundedRectangle(cornerRadius:16))
    }
    var stylePanel:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Yazı stili").font(.headline)
            Picker("Stil",selection:$studio.style){
                Text("Buz mavisi").tag("ice");Text("Beyaz").tag("white");Text("İtalik").tag("italic");Text("Fark").tag("difference")
            }.labelsHidden().pickerStyle(.segmented)
            if studio.style=="difference" {
                Text("Harflerin içindeki renkler videoyla birlikte değişir.").font(.caption).foregroundStyle(soft)
            }
            HStack {Text("Boyut");Slider(value:$studio.scale,in:0.45...1.5);Text("\(Int(studio.scale*100))%").monospacedDigit()}
            HStack {Text("Konum");Slider(value:$studio.position,in:0.2...0.8);Text("\(Int(studio.position*100))%").monospacedDigit()}
            Button("Sıfırla"){studio.position=0.5;studio.scale=1;studio.style="ice"}
        }.padding(16).frame(width:325)
    }
    var framing:some View{
        VStack(alignment:.leading,spacing:11){
            HStack{
                Text("Kadraj").font(.headline)
                Spacer()
                Text("\(String(studio.dimensions.0)) × \(String(studio.dimensions.1))").font(.caption).foregroundStyle(soft)
            }
            HStack{
                Picker("Oran",selection:$studio.ratio){
                    ForEach(["9:16","4:5","1:1","16:9"],id:\.self){Text($0).tag($0)}
                }.labelsHidden().pickerStyle(.segmented)
                Picker("Kalite",selection:$studio.quality){
                    Text("720p").tag(720);Text("1080p").tag(1080);Text("4K").tag(2160)
                }.labelsHidden().frame(width:84)
            }
            Picker("Kadraj",selection:$studio.layout){
                Text("Sahne").tag("stage");Text("Sığdır").tag("fit");Text("Doldur").tag("fill")
            }.labelsHidden().pickerStyle(.segmented).help("Sahne, videoyu siyah zeminin ortasına yerleştirir. Sığdır, tüm görüntüyü korur.")
            HStack(spacing:8){
                TextField("Üst başlık",text:$studio.heading).textFieldStyle(.plain)
                    .onChange(of:studio.heading){_,s in if s.count>150 {studio.heading=String(s.prefix(150))}}
                    .padding(10).background(ink,in:RoundedRectangle(cornerRadius:9))
                Button {studio.pause();showHooks=true} label:{
                    Label("Hook",systemImage:"books.vertical").fontWeight(.medium).foregroundStyle(teal)
                }.buttonStyle(.plain).fixedSize().help("Hook arşivinden seç veya yeni başlık ekle")
                Button {showTitleStyle=true} label:{
                    Image(systemName:"slider.horizontal.3").frame(width:28,height:28)
                        .background(Color.white.opacity(0.06),in:Circle())
                }.buttonStyle(.plain).help("Başlık boyutu ve konumu").accessibilityLabel("Başlık ayarları")
                    .popover(isPresented:$showTitleStyle){HookControls(studio:studio)}
            }
        }.padding(14).background(panel,in:RoundedRectangle(cornerRadius:16))
    }
    var lyrics:some View {
        VStack(alignment:.leading,spacing:9){
            HStack{
                Text("Sözler").font(.headline)
                if !studio.cues.isEmpty {Text("\(studio.cues.count)").font(.caption).foregroundStyle(soft)}
                Spacer()
                Picker("Dil",selection:$studio.language){
                    Text("Otomatik").tag("auto");Text("Türkçe").tag("tr");Text("İngilizce").tag("en")
                    Text("İspanyolca").tag("es");Text("Almanca").tag("de");Text("Fransızca").tag("fr")
                }.labelsHidden().controlSize(.small).frame(width:94).help("Şarkının dili")
                Button {showStyle=true} label:{Label("Stil",systemImage:"textformat").foregroundStyle(teal)}
                    .buttonStyle(.plain).popover(isPresented:$showStyle){stylePanel}
                TinyButton(symbol:"plus",hint:"Bu ana kelime ekle"){studio.addWord()}
            }
            HStack {
                Button(action:studio.transcription){
                    Label(studio.cues.isEmpty ? "Sözleri çıkar":"Yeniden çıkar",systemImage:"waveform")
                        .fontWeight(.semibold).frame(maxWidth:.infinity).frame(height:30).background(teal.opacity(0.11),in:RoundedRectangle(cornerRadius:9)).foregroundStyle(teal)
                }.buttonStyle(.plain)
                    .help("Eksik bölümler vokal filtresiyle kısa parçalar hâlinde taranır. Uzun kelime süreleri otomatik düzeltilir.")
                Button {studio.pause();showLyrics=true} label:{
                    Label("Sözleri yapıştır",systemImage:"doc.on.clipboard")
                        .fontWeight(.medium).frame(maxWidth:.infinity).frame(height:30)
                        .background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain).help("Kendi sözlerini seçili sese göre zamanla")
            }.font(.system(size:12)).lineLimit(1)
            if studio.cues.isEmpty{
                Text(studio.audioFile==nil ? "Sözler Mac’inde çıkarılır. Kelimeleri ve zamanlarını buradan düzeltebilirsin.":"Eklediğin müziğin seçili bölümünden sözleri çıkarabilirsin.").font(.system(size:12)).foregroundStyle(soft).lineSpacing(3).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center).multilineTextAlignment(.center)
            } else {
                ScrollViewReader {proxy in
                    ScrollView {
                        LazyVStack(spacing:4) {
                            ForEach($studio.cues){$cue in WordLine(studio:studio,cue:$cue).id(cue.id)}
                        }
                    }.onChange(of:studio.current?.id) {_,id in if studio.playing,let id=id {proxy.scrollTo(id,anchor:.center)} }
                    .onChange(of:studio.cues.count){old,new in if new==old+1,let added=studio.cues.first(where:{$0.text.isEmpty}) {proxy.scrollTo(added.id,anchor:.center)}}
                }
            }
        }.padding(14).frame(maxHeight:.infinity).background(panel,in:RoundedRectangle(cornerRadius:16))
    }
    var body:some View{
        VStack(spacing:12){
            if let url=studio.file {
                HStack {
                    Text(url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(timeText(studio.shownStart)+" – "+timeText(studio.shownStart+studio.duration)+" / "+timeText(studio.total))
                        .foregroundStyle(soft).font(.caption).monospacedDigit().fixedSize()
                    Button("Video değiştir…",action:studio.choose).disabled(studio.running)
                    Button("Projeyi kapat"){
                        studio.pause()
                        closing=true
                    }.disabled(studio.running).help("Dosyaları koruyarak düzenleyiciyi sıfırla")
                }
                AudioStrip(studio:studio).disabled(studio.running)
                HStack(spacing:15) {
                    stage
                    VStack(spacing:12){framing;lyrics}.frame(width:320)
                }.disabled(studio.running)
                if studio.running {
                    HStack {
                        if studio.progress<0 {ProgressView().controlSize(.small)}
                        Text(studio.state).lineLimit(1)
                        if studio.progress>=0 {ProgressView(value:studio.progress).frame(maxWidth:180)}
                        Spacer();Button("İptal",action:studio.stop)
                    }.frame(height:40)
                } else {
                    HStack(spacing:10){
                        if !studio.problem.isEmpty {Text(studio.problem).foregroundStyle(.orange).lineLimit(3).font(.caption)}
                        else if let result=studio.output {
                            Button {NSWorkspace.shared.activateFileViewerSelecting([result])} label:{Label("Finder’da göster",systemImage:"checkmark.circle.fill").foregroundStyle(teal)}.buttonStyle(.plain)
                        } else if !studio.matchNotice.isEmpty {
                            Label(studio.matchNotice,systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(teal)
                        } else {
                            Text(studio.total>30 && studio.from==0 && studio.until==30 ? "İlk 30 saniye seçili. Kes ile değiştir.":"MP4  ·  H.264  ·  Yüksek kalite").font(.caption).foregroundStyle(soft)
                        }
                        Spacer()
                        Button(action:studio.export) {
                            Label("Dışa aktar",systemImage:"square.and.arrow.up").font(.system(size:14,weight:.bold))
                              .frame(width:157,height:40).foregroundStyle(ink).background(teal,in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }
                }
            } else {blank}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .sheet(isPresented:$showLyrics){LyricsSheet(studio:studio)}
        .sheet(isPresented:$showHooks){HookPicker(studio:studio)}
        .alert("Proje kapatılsın mı?",isPresented:$closing){
            Button("Vazgeç",role:.cancel){}
            Button("Projeyi kapat",role:.destructive){studio.closeProject()}
        } message:{
            Text("Düzenleyici sıfırlanacak ve buradaki düzenlemeler silinecek. Kaynak dosyalar ve dışa aktardığın videolar Mac’inde kalacak.")
        }
        .overlay(RoundedRectangle(cornerRadius:18).stroke(over ? teal:Color.clear,lineWidth:2))
        .dropDestination(for:URL.self){urls,_ in
            guard let url=urls.first,url.isFileURL,!studio.running else{return false}
            if UTType(filenameExtension:url.pathExtension)?.conforms(to:.audio)==true {
                if studio.file==nil {studio.problem="Önce videoyu aç, sonra ses dosyasını sürükle."}
                else {studio.setAudio(url)}
            } else {studio.load(url)}
            return true
        } isTargeted:{over=$0}
        .onDisappear{studio.pause()}
    }
}
