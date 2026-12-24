import SwiftUI
import AppKit
import ImageIO

func stamp(_ t:Int) -> String {
    t>=3600 ? String(format:"%d:%02d:%02d",t/3600,(t/60)%60,t%60) : String(format:"%d:%02d",t/60,t%60)
}
func parseStamp(_ text:String)->Int? {
    let parts=text.trimmingCharacters(in:.whitespaces).split(separator:":",omittingEmptySubsequences:false)
    guard (1...3).contains(parts.count) else{return nil}
    var value=0
    for (i,p) in parts.enumerated(){
        guard p.count<=6, p.allSatisfy({$0.isNumber}),let x=Int(p), x>=0, (i==0 || x<60) else{return nil}
        value=value*60+x
    }
    return value<100000000 ? value:nil
}
struct Cut:Equatable {
    let start:Int
    let end:Int
    var label:String {stamp(start)+" – "+stamp(end)}
}
func supportedClip(_ input:String)->String? {
    let s=input.trimmingCharacters(in:.whitespacesAndNewlines)
    guard s.utf8.count<4096, !s.contains(where:{$0.isWhitespace}), let u=URLComponents(string:s),
          ["http","https"].contains(u.scheme?.lowercased() ?? ""),let h=u.host?.lowercased(),
          u.user==nil,u.password==nil,u.port==nil else{return nil}
    let parts=u.path.split(separator:"/")
    func site(_ root:String)->Bool {h==root || h.hasSuffix("."+root)}
    let kind=parts.first.map(String.init) ?? ""
    var ok=false
    if site("youtube.com"){
        ok=(kind=="watch" && u.queryItems?.contains(where:{$0.name=="v" && !($0.value ?? "").isEmpty})==true) ||
        (["shorts","live","embed"].contains(kind) && parts.count>1)
    } else if site("youtu.be"){ok=parts.count==1}
    else if site("instagram.com"){ok=parts.count>1 && ["p","reel","reels","tv"].contains(kind)}
    else if site("tiktok.com"){ok=parts.contains("video") || kind=="t" || (["vm.tiktok.com","vt.tiktok.com"].contains(h) && parts.count>0)}
    else if site("soundcloud.com"){ok=parts.count>=2}
    else if site("vimeo.com"){ok=parts.contains(where:{Int($0) != nil})}
    return ok ? s:nil
}

struct Prediction:Decodable {
    let mb:Double
    let res:Int
    let rough:Bool
}
struct Clip:Decodable {
    let title:String
    let author:String
    let seconds:Double
    let live:Bool
    let video:[String:Prediction]
    var duration:String {
        if live {return "CANLI"}
        guard seconds.isFinite, seconds>0, seconds<1e12 else { return "Süre bilinmiyor" }
        let t=Int(seconds.rounded())
        return t>=3600 ? String(format:"%d:%02d:%02d",t/3600,(t/60)%60,t%60) : String(format:"%d:%02d",t/60,t%60)
    }
    func estimate(_ fmt:String,_ q:Int,_ cut:Cut?=nil) -> String? {
        guard !live else {return nil}
        let ratio = (cut != nil && seconds>0) ? Double(cut!.end-cut!.start)/seconds : 1
        let mb = (fmt=="mp3" ? seconds*Double(q==0 ? 245:q)/8000 : video[String(q)]?.mb ?? 0)*ratio
        guard mb.isFinite && mb>0 else {return nil}
        if mb<0.1 {return "< 0,1 MB"}
        let n=mb.formatted(.number.locale(Locale(identifier:"tr_TR")).precision(.fractionLength(mb<100 ? 1:0)))
        return "≈ "+n+" MB"
    }
}
struct PreviewData {
    var clip:Clip
    var image:NSImage?=nil
}
func thumbnail(_ data:Data) -> NSImage? {
    guard let source=CGImageSourceCreateWithData(data as CFData,nil) else {return nil}
    let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                 kCGImageSourceCreateThumbnailWithTransform:true,
                 kCGImageSourceThumbnailMaxPixelSize:480] as CFDictionary
    guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options) else {return nil}
    return NSImage(cgImage:cg,size:.zero)
}


let teal = Color(red:0.36,green:0.93,blue:0.76)
let ink = Color(red:0.055,green:0.071,blue:0.09)
let panel = Color(red:0.098,green:0.12,blue:0.147)
let soft = Color(red:0.66,green:0.71,blue:0.77)
let python = Bundle.main.object(forInfoDictionaryKey: "IndirgecPython") as? String
    ?? "/opt/homebrew/opt/python@3.13/bin/python3.13"
struct Event:Decodable { let kind:String; let text:String; let progress:Double }
enum StateKind { case waiting, active, complete, failed, stopped }
func qualityName(_ value:Int,_ format:String) -> String {
    switch (format,value) {
    case ("mp3",0): return "En iyi · VBR"
    case ("mp3",_): return "\(value) kbps"
    case (_,0): return "En yüksek"
    case (_,2160): return "2160p · 4K"
    default: return "\(value)p"
    }
}
struct Item:Identifiable {
    let id=UUID()
    let url:String
    let format:String
    let folder:String
    var quality:Int=0
    var cut:Cut?=nil
    var measured:String=""
    var name:String
    var state:StateKind = .waiting
    var status="Sırada"
    var progress:Double = -1
    var file:String=""
}
func size(_ path:String) -> String {
    let n=(try? FileManager.default.attributesOfItem(atPath:path)[.size] as? Int64) ?? 0
    return ByteCountFormatter.string(fromByteCount:n,countStyle:.file)
}
class Store: ObservableObject {
    let studio=Studio()
    @Published var editing=false
    func editVideo(_ path:String) {
        editing=true
        studio.load(URL(fileURLWithPath:path))
    }
    @Published var cut:Cut?
    @Published var smartClipboard=UserDefaults.standard.object(forKey:"smartClipboard") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(smartClipboard,forKey:"smartClipboard")
            boardCount=NSPasteboard.general.changeCount
        }
    }
    @Published var quickNote=""
    private var boardCount=NSPasteboard.general.changeCount
    private var boardTimer:Timer?
    private var autoText=""
    func monitor(){
        boardTimer=Timer.scheduledTimer(withTimeInterval:0.8,repeats:true){ [weak self] _ in self?.checkBoard() }
    }
    func checkBoard(){
        guard smartClipboard else{return}
        let paste=NSPasteboard.general
        guard paste.changeCount != boardCount else{return}
        boardCount=paste.changeCount
        guard (text.isEmpty || text==autoText),cut==nil else{return}
        let types=paste.types?.map{$0.rawValue} ?? []
        guard !types.contains(where:{$0.contains("ConcealedType") || $0.contains("TransientType") || $0.contains("AutoGeneratedType")}),
              let raw=paste.string(forType:.string),let link=supportedClip(raw),link != text else{return}
        autoText=link
        text=link
        previewLink(0)
    }
    func quickAdd(_ fmt:String){
        guard let raw=NSPasteboard.general.string(forType:.string),let link=supportedClip(raw) else{
            quickNote="Önce desteklenen bir video veya müzik bağlantısı kopyala."
            return
        }
        let q=fmt=="mp3" ? audioQuality:videoQuality
        if enqueue([link],fmt,q,nil) {
            quickNote=fmt.uppercased()+" sıraya eklendi."
            if text==link && cut==nil {text="";previewLink(0)}
            boardCount=NSPasteboard.general.changeCount
            next()
        } else {quickNote="Bu bağlantı zaten sırada."}
    }
    @discardableResult
    func enqueue(_ urls:[String],_ fmt:String,_ q:Int,_ range:Cut?) -> Bool {
        var added=false
        var at=jobs.firstIndex{ $0.state != .active && $0.state != .waiting } ?? jobs.count
        for u in urls {
            if jobs.contains(where:{$0.url==u && $0.format==fmt && $0.quality==q && $0.cut==range && ($0.state == .active || $0.state == .waiting)}) {continue}
            let name=(previewURL==u ? preview?.clip.title:nil) ?? u
            jobs.insert(Item(url:u,format:fmt,folder:folder,quality:q,cut:range,name:name),at:at)
            at+=1
            added=true
        }
        return added
    }
    @Published var preview:PreviewData?
    @Published var previewIndex=0
    @Published var previewError=false
    @Published var loading=false
    private var previewURL=""
    private var previewID=UUID()
    private var previewProcess:Process?
    private var previewCache=[String:PreviewData]()
    func stopPreview(){
        previewID=UUID()
        if let p=previewProcess,p.isRunning {p.terminate()}
        previewProcess=nil
        loading=false
    }
    func previewLink(_ index:Int,force:Bool=false) {
        let urls=links
        let url=urls.indices.contains(index) ? urls[index]:""
        if urls.count != 1 || previewURL != url {cut=nil}
        if !force && url==previewURL && index==previewIndex {return}
        stopPreview()
        previewIndex=index
        previewURL=url
        preview=nil
        previewError=false
        if url.isEmpty {previewCache.removeAll();return}
        previewCache=previewCache.filter{urls.contains($0.key)}
        if !force,let known=previewCache[url] {preview=known;return}
        let key=previewID
        loading=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.38) { [weak self] in
            guard let self=self,self.previewID==key else {return}
            let p=Process(),pipe=Pipe()
            self.previewProcess=p
            p.executableURL=URL(fileURLWithPath:python)
            p.arguments=["-I","-B",Bundle.main.resourceURL!.appendingPathComponent("worker.py").path,"preview",url]
            p.standardOutput=pipe;p.standardError=FileHandle.nullDevice;p.standardInput=FileHandle.nullDevice
            p.currentDirectoryURL=Bundle.main.resourceURL
            do {try p.run()} catch {self.endPreview(key);return}
            DispatchQueue.main.asyncAfter(deadline:.now()+45){[weak self] in
                if self?.previewID==key && p.isRunning { p.terminate() }
            }
            DispatchQueue.global(qos:.userInitiated).async {
                let h=pipe.fileHandleForReading
                var buffer=Data()
                while true {
                    let chunk=h.availableData
                    if chunk.isEmpty {break}
                    buffer.append(chunk)
                    while let end=buffer.firstIndex(of:10) {
                        let line=buffer[..<end]
                        if let meta=try? JSONDecoder().decode(Clip.self,from:line) {
                            DispatchQueue.main.async {
                                guard self.previewID==key else {return}
                                self.preview=PreviewData(clip:meta,image:self.preview?.image)
                            }
                        } else if let ev=try? JSONDecoder().decode(Event.self,from:line),ev.kind=="cover",let bytes=Data(base64Encoded:ev.text),let img=thumbnail(bytes){
                            DispatchQueue.main.async {
                                guard self.previewID==key else {return}
                                self.preview?.image=img
                            }
                        }
                        buffer.removeSubrange(...end)
                    }
                }
                p.waitUntilExit()
                DispatchQueue.main.async {self.endPreview(key)}
            }
        }
    }
    private func endPreview(_ key:UUID){
        guard previewID==key else{return}
        loading=false
        previewProcess=nil
        previewError=preview==nil
        if let data=preview {
            if previewCache.count>=12 {previewCache.removeAll()}
            previewCache[previewURL]=data
        }
    }
    @Published var text=""
    @Published var format="mp3"
    @Published var audioQuality=UserDefaults.standard.integer(forKey:"mp3Quality") {
        didSet { UserDefaults.standard.set(audioQuality,forKey:"mp3Quality") }
    }
    @Published var videoQuality=UserDefaults.standard.integer(forKey:"mp4Quality") {
        didSet { UserDefaults.standard.set(videoQuality,forKey:"mp4Quality") }
    }
    var quality:Int {
        get {format=="mp3" ? audioQuality:videoQuality}
        set {if format=="mp3" {audioQuality=newValue} else {videoQuality=newValue}}
    }
    var options:[Int] {format=="mp3" ? [0,320,256,192,128] : [0,2160,1440,1080,720,480,360]}
    var hint:String {
        if format=="mp3" {
            if quality==0 {return "Değişken bit hızı, müziğin yoğunluğuna göre ayarlanır."}
            return "2 saatlik bir kayıt yaklaşık \(Int((Double(quality)*0.9).rounded())) MB yer kaplar."
        }
        return quality==0 ? "Kaynağın sunduğu en yüksek çözünürlük kullanılır." : "En fazla \(quality)p indirilir. Düşük çözünürlüklü videolar büyütülmez."
    }
    @Published var jobs=[Item]()
    @Published var folder=UserDefaults.standard.string(forKey:"folder") ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0].appendingPathComponent("indirgec").path
    @Published var message=""
    @Published var updating=false
    @Published var busy=false
    private var process:Process?
    private var current:UUID?
    private var stopping=false
    private let detector=try! NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue)
    init() {
        let measured=UserDefaults.standard.dictionary(forKey:"measurements") as? [String:String] ?? [:]
        for file in UserDefaults.standard.stringArray(forKey:"recent") ?? [] where FileManager.default.fileExists(atPath:file) {
            let path=URL(fileURLWithPath:file)
            jobs.append(Item(url:"",format:path.pathExtension,folder:path.deletingLastPathComponent().path,measured:measured[file] ?? "",name:path.deletingPathExtension().lastPathComponent,state:.complete,status:size(file),progress:1,file:file))
        }
    }
    func save() {
        var stats=[String:String]()
        for item in jobs.filter({$0.state == .complete}).prefix(60) {stats[item.file]=item.measured}
        UserDefaults.standard.set(stats,forKey:"measurements")
        let paths=jobs.filter{$0.state == .complete}.map{$0.file}
        UserDefaults.standard.set(Array(paths.prefix(60)),forKey:"recent")
    }
    func choose() {
        let p=NSOpenPanel()
        p.canChooseFiles=false; p.canChooseDirectories=true; p.allowsMultipleSelection=false
        p.canCreateDirectories=true; p.prompt="Seç"
        if p.runModal() == .OK, let path=p.url?.path {
            folder=path; UserDefaults.standard.set(path,forKey:"folder")
        }
    }
    func showFolder(){
        do {try FileManager.default.createDirectory(atPath:folder,withIntermediateDirectories:true)
            NSWorkspace.shared.open(URL(fileURLWithPath:folder))
        } catch {message="Klasör açılamadı. Başka bir klasör seç."}
    }
    var links:[String] {
        var found=[String]()
        for match in detector.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            if let u=match.url,["https","http"].contains(u.scheme?.lowercased() ?? ""),u.host != nil,!found.contains(u.absoluteString) {found.append(u.absoluteString)}
        }
        return found
    }
    func add() {
        let urls=links
        if urls.isEmpty { message="Geçerli bir video veya müzik bağlantısı yapıştır."; return }
        message=""
        guard enqueue(urls,format,quality,urls.count==1 ? cut:nil) else {
            message="Bu bağlantı zaten sırada.";return
        }
        text="";cut=nil;previewLink(0);next()
    }
    func cancel(_ id:UUID) {
        if current==id,let p=process,p.isRunning {
            stopping=true
            p.interrupt()
            DispatchQueue.main.asyncAfter(deadline:.now()+3){ if p.isRunning { p.terminate() } }
        } else if current != id { jobs.removeAll{$0.id==id};save() }
    }
    func retry(_ id:UUID) {
        guard let i=jobs.firstIndex(where:{$0.id==id}) else{return}
        var job=jobs.remove(at:i)
        job.state = .waiting;job.status="Sırada";job.progress = -1
        let at=jobs.firstIndex{ $0.state != .active && $0.state != .waiting } ?? jobs.count
        jobs.insert(job,at:at);next()
    }
    func update(){
        guard !busy else{return}
        updating=true;message="İndirme aracı güncelleniyor…"
        run(["update"])
    }
    func next() {
        guard !busy,let i=jobs.firstIndex(where:{$0.state == .waiting}) else{return}
        jobs[i].state = .active; jobs[i].status="Başlıyor…"
        current=jobs[i].id
        run([jobs[i].url,jobs[i].format,jobs[i].folder,String(jobs[i].quality),String(jobs[i].cut?.start ?? 0),String(jobs[i].cut?.end ?? 0)])
    }
    func run(_ args:[String]){
        busy=true;stopping=false
        let p=Process(),pipe=Pipe()
        process=p
        p.executableURL=URL(fileURLWithPath:python)
        p.arguments=["-I","-B",Bundle.main.resourceURL!.appendingPathComponent("worker.py").path]+args
        p.standardOutput=pipe;p.standardError=FileHandle.nullDevice;p.standardInput=FileHandle.nullDevice
        p.currentDirectoryURL=Bundle.main.resourceURL
        do {try p.run()} catch { finish(); return }
        DispatchQueue.global(qos:.userInitiated).async {
            let h=pipe.fileHandleForReading
            var buffer=Data()
            while true {
                let bytes=h.availableData
                if bytes.isEmpty {break}
                buffer.append(bytes)
                while let end=buffer.firstIndex(of:10) {
                    let line=buffer[..<end]
                    if let ev=try? JSONDecoder().decode(Event.self,from:line){
                        DispatchQueue.main.async {self.receive(ev)}
                    }
                    buffer.removeSubrange(...end)
                }
            }
            p.waitUntilExit()
            DispatchQueue.main.async {self.finish()}
        }
    }
    func receive(_ e:Event) {
        if updating {
            if e.kind=="updated" {message="İndirme aracı güncel · "+e.text}
            if e.kind=="error" {message="Güncelleme tamamlanamadı. Mevcut sürüm korunuyor."}
            return
        }
        guard let i=jobs.firstIndex(where:{$0.id==current}) else {return}
        switch e.kind {
        case "quality": jobs[i].measured=e.text
        case "title": jobs[i].name=e.text
        case "status": jobs[i].progress=e.progress;jobs[i].status=e.text
        case "error": jobs[i].state = .failed;jobs[i].status=e.text
        case "done":
            jobs[i].file=e.text;jobs[i].progress=1;jobs[i].state = .complete
            jobs[i].status=size(e.text)
            if jobs[i].name==jobs[i].url {jobs[i].name=URL(fileURLWithPath:e.text).deletingPathExtension().lastPathComponent}
            save()
        default:break
        }
    }
    func finish(){
        if updating && message=="İndirme aracı güncelleniyor…" {message="Güncelleme başlatılamadı."}
        if let i=jobs.firstIndex(where:{$0.id==current}),jobs[i].state == .active {
            jobs[i].state=stopping ? .stopped : .failed
            jobs[i].status=stopping ? "İptal edildi" : "İşlem tamamlanamadı. Python ve FFmpeg kurulumunu kontrol et."
        }
        busy=false;updating=false;current=nil;process=nil;next()
    }
}

struct TinyButton:View {
    var symbol:String
    var hint:String
    var action:()->Void
    @State private var hover=false
    var body:some View {
        Button(action:action){
            Image(systemName:symbol).frame(width:28,height:28)
                .background(Color.white.opacity(hover ? 0.13:0.05),in:Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).onHover{hover=$0}
    }
}
struct Row: View {
    @ObservedObject var model:Store
    var job:Item
    var body:some View {
        HStack(spacing:13) {
            Image(systemName:job.format=="mp3" ? "waveform":"film")
                .font(.system(size:18,weight:.medium)).foregroundStyle(teal)
                .frame(width:40,height:40).background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
            VStack(alignment:.leading,spacing:5){
                Text(job.name).lineLimit(1).font(.system(size:14,weight:.medium)).truncationMode(.middle).help(job.name)
                HStack(spacing:6){
                    Text(job.format.uppercased()).fontWeight(.semibold)
                    if !job.measured.isEmpty { Text(job.measured) }
                    else if job.state != .complete { Text(qualityName(job.quality,job.format)) }
                    Text("·")
                    if job.state == .complete {Image(systemName:"checkmark.circle.fill").foregroundStyle(teal)}
                    if job.state == .active && job.progress<0 { ProgressView().controlSize(.mini) }
                    Text(job.status).foregroundStyle(job.state == .failed ? .orange:soft).lineLimit(2).help(job.status)
                }.font(.system(size:12)).foregroundStyle(soft)
                if job.state == .active && job.progress>=0 {
                    ProgressView(value:job.progress).tint(teal).controlSize(.small)
                }
            }
            Spacer(minLength:2)
            if job.state == .complete {
                if job.format=="mp4" {
                    TinyButton(symbol:"slider.horizontal.3",hint:"Videoyu düzenle"){model.editVideo(job.file)}
                }
                TinyButton(symbol:"play.fill",hint:"Dosyayı aç"){
                    if !NSWorkspace.shared.open(URL(fileURLWithPath:job.file)) {model.message="Dosya açılamadı."}
                }
                TinyButton(symbol:"folder",hint:"Finder’da göster"){
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:job.file)])
                }
            } else if job.state == .stopped || job.state == .failed {
                TinyButton(symbol:"arrow.clockwise",hint:"Yeniden dene"){model.retry(job.id)}
            }
            TinyButton(symbol:"xmark",hint:job.state == .active ? "İptal et":"Listeden kaldır"){model.cancel(job.id)}
        }.padding(14).background(panel,in:RoundedRectangle(cornerRadius:15))
    }
}
struct CutButton:View {
    @ObservedObject var model:Store
    let duration:Int
    @State private var opened=false
    @State private var from=""
    @State private var to=""
    var proposed:Cut? {
        guard let a=parseStamp(from),let b=parseStamp(to),b>a,b<=duration else{return nil}
        return Cut(start:a,end:b)
    }
    var body:some View {
        Button {
            from=stamp(model.cut?.start ?? 0)
            to=stamp(model.cut?.end ?? duration)
            opened=true
        } label:{
            Label(model.cut?.label ?? "Bölüm seç",systemImage:"scissors")
                .font(.system(size:12,weight:.medium)).foregroundStyle(teal).lineLimit(1)
        }.buttonStyle(.plain).help("Başlangıç ve bitiş zamanını seç")
        .popover(isPresented:$opened,arrowEdge:.bottom){
            VStack(alignment:.leading,spacing:14){
                HStack {
                    Label("Bölüm seç",systemImage:"scissors").font(.headline)
                    Spacer()
                    Text(stamp(duration)).monospacedDigit().foregroundStyle(soft)
                }
                HStack(spacing:16) {
                    VStack(alignment:.leading) {
                        Text("Başlangıç").foregroundStyle(soft)
                        TextField("0:00",text:$from).accessibilityLabel("Başlangıç")
                    }
                    VStack(alignment:.leading) {
                        Text("Bitiş").foregroundStyle(soft)
                        TextField(stamp(duration),text:$to).accessibilityLabel("Bitiş")
                    }
                }.monospacedDigit().textFieldStyle(.roundedBorder)
                if let value=proposed {
                    GeometryReader {g in
                        Capsule().fill(.white.opacity(0.14))
                        Capsule().fill(teal).frame(width:max(2,g.size.width*Double(value.end-value.start)/Double(duration)))
                            .offset(x:g.size.width*Double(value.start)/Double(duration))
                    }.frame(height:4)
                    Text("Seçilen süre  ·  "+stamp(value.end-value.start)).foregroundStyle(teal)
                } else {
                    Text("Başlangıç bitişten önce olmalı. Video süresini aşma.").font(.caption).foregroundStyle(.orange)
                }
                Text("Dakika:saniye veya saat:dakika:saniye gir.").font(.caption).foregroundStyle(soft)
                HStack {
                    Button("Tümünü seç"){model.cut=nil;opened=false}
                    Spacer()
                    Button("Uygula"){
                        if let c=proposed {model.cut=(c.start==0 && c.end==duration) ? nil:c;opened=false}
                    }.keyboardShortcut(.defaultAction).disabled(proposed==nil)
                }
            }.padding(18).frame(width:308).preferredColorScheme(.dark)
        }
    }
}
struct QuickPanel:View {
    @ObservedObject var model:Store
    @Environment(\.openWindow) private var showWindow
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label("indirgec",systemImage:"waveform").font(.headline).foregroundStyle(teal)
                Spacer()
                Button("Pencereyi aç") {
                    showWindow(id:"main")
                    NSApp.activate(ignoringOtherApps:true)
                    for w in NSApp.windows where w.title=="indirgec" {
                        w.deminiaturize(nil);w.makeKeyAndOrderFront(nil)
                    }
                }.buttonStyle(.plain)
            }
            Divider()
            Text("Panodaki bağlantıyı indir").font(.subheadline).foregroundStyle(soft)
            HStack(spacing:10){
                ForEach(["mp3","mp4"],id:\.self){fmt in
                    Button {model.quickAdd(fmt)} label:{
                        VStack(spacing:5){
                            Label(fmt.uppercased(),systemImage:fmt=="mp3" ? "music.note":"video").fontWeight(.semibold).foregroundStyle(teal)
                            Text(qualityName(fmt=="mp3" ? model.audioQuality:model.videoQuality,fmt)).font(.caption)
                        }.frame(maxWidth:.infinity).padding(.vertical,10).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if !model.quickNote.isEmpty {Text(model.quickNote).font(.caption).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)}
            if let item=model.jobs.first(where:{$0.state == .active}) ?? model.jobs.first {
                VStack(alignment:.leading,spacing:4){
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text((item.state == .complete ? "Tamamlandı · ":"")+item.status).font(.caption).foregroundStyle(soft).lineLimit(2)
                    if item.state == .active && item.progress>=0 {ProgressView(value:item.progress).tint(teal)}
                }
            }
            Divider()
            HStack {
                Button(action:model.showFolder){Label("Klasörü aç",systemImage:"folder")}
                Spacer()
                Button("Çık"){NSApp.terminate(nil)}
            }.buttonStyle(.plain)
        }.padding(16).frame(width:288).preferredColorScheme(.dark).onAppear{model.quickNote=""}
    }
}

struct PreviewCard:View {
    @ObservedObject var model:Store
    var photo:some View {
        ZStack(alignment:.bottomTrailing) {
            ZStack {
                ink
                if let image=model.preview?.image {
                    Image(nsImage:image).resizable().scaledToFill().frame(width:144,height:81).clipped()
                } else if model.loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName:"photo").font(.title2).foregroundStyle(soft)
                }
            }.frame(width:144,height:81)
            if let clip=model.preview?.clip {
                Text(clip.duration).font(.system(size:11,weight:.semibold)).monospacedDigit()
                    .foregroundStyle(.white).padding(.horizontal,6).padding(.vertical,3)
                    .background(.black.opacity(0.8),in:RoundedRectangle(cornerRadius:5)).padding(5)
                    .accessibilityLabel("Süre "+clip.duration)
            }
        }.clipShape(RoundedRectangle(cornerRadius:10))
    }
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:14) {
                photo
                if let clip=model.preview?.clip {
                    VStack(alignment:.leading,spacing:6) {
                        Text(clip.title).lineLimit(model.links.count==1 ? 1:2).font(.system(size:15,weight:.semibold)).help(clip.title)
                        if !clip.author.isEmpty {
                            Text(clip.author).font(.system(size:12)).foregroundStyle(soft).lineLimit(1)
                        }
                        if model.links.count==1 && !clip.live && clip.seconds>=1 && clip.seconds<100000000 {
                            CutButton(model:model,duration:Int(clip.seconds.rounded()))
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    VStack(alignment:.trailing,spacing:5){
                        Text(model.cut==nil ? "Tahmini boyut":"Bölüm boyutu").font(.system(size:11)).foregroundStyle(soft)
                        if let size=clip.estimate(model.format,model.quality,model.cut) {
                            Text(size).font(.system(size:17,weight:.bold,design:.rounded)).foregroundStyle(teal).monospacedDigit()
                        } else {
                            Text(model.loading ? "Hesaplanıyor…":"Bilinmiyor").font(.system(size:13)).foregroundStyle(soft)
                        }
                        if model.format=="mp4",let choice=clip.video[String(model.quality)],choice.res>0 {
                            Text("MP4 · "+String(choice.res)+"p").font(.system(size:11)).foregroundStyle(soft)
                        } else if model.format=="mp3" {
                            Text(model.quality==0 ? "MP3 · VBR":"MP3 · "+String(model.quality)+" kbps").font(.system(size:11)).foregroundStyle(soft)
                        }
                    }.fixedSize().help("Dönüştürme ve değişken bit hızı nedeniyle gerçek boyut farklı olabilir.")
                } else if model.previewError {
                    Text("Önizleme alınamadı. İndirmeyi yine de deneyebilirsin.").foregroundStyle(soft).lineLimit(2)
                    Spacer()
                    TinyButton(symbol:"arrow.clockwise",hint:"Önizlemeyi yenile"){model.previewLink(model.previewIndex,force:true)}
                } else {
                    Text("Video bilgileri alınıyor…").foregroundStyle(soft)
                    Spacer()
                }
            }
            if model.links.count>1 {
                HStack(spacing:12) {
                    TinyButton(symbol:"chevron.left",hint:"Önceki bağlantı"){model.previewLink(model.previewIndex-1)}.disabled(model.previewIndex==0)
                    Text("Bağlantı \(model.previewIndex+1) / \(model.links.count)").monospacedDigit().font(.caption).foregroundStyle(soft)
                    TinyButton(symbol:"chevron.right",hint:"Sonraki bağlantı"){model.previewLink(model.previewIndex+1)}.disabled(model.previewIndex+1>=model.links.count)
                }
            }
        }
    }
}

struct MainView:View {
    @ObservedObject var model:Store
    @FocusState var focus:Bool
    @State var hover=false
    var top:some View {
        HStack(spacing:11){
            Image(systemName:"waveform").font(.system(size:24,weight:.bold)).foregroundStyle(ink)
                .frame(width:40,height:40).background(teal,in:RoundedRectangle(cornerRadius:12))
            Text("indirgec").font(.system(size:28,weight:.bold,design:.rounded))
            Spacer()
            Picker("Sekme",selection:$model.editing) {
                Text("İndir").tag(false)
                Text("Düzenle").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:177)
            Spacer()
            Button(action:model.showFolder){Label("Klasörü aç",systemImage:"folder").padding(.horizontal,13).frame(height:32)
                .background(.white.opacity(0.07),in:Capsule())}.buttonStyle(.plain)
            Menu {
                Toggle("Akıllı pano",isOn:$model.smartClipboard)
                Divider()
                Button("Kayıt klasörünü değiştir…",action:model.choose)
                Button("İndirme aracını güncelle",action:model.update).disabled(model.busy)
                Divider()
                Button("Tamamlananları listeden kaldır"){model.jobs.removeAll{$0.state == .complete};model.save()}
            } label: {Image(systemName:"ellipsis.circle").font(.system(size:19)).frame(width:30,height:32)}
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Ayarlar")
        }
    }
    @State private var showingQuality=false
    var qualityControl:some View {
        Button { showingQuality=true } label:{
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:2) {
                    Text("Kalite").font(.system(size:11)).foregroundStyle(soft)
                    Text(qualityName(model.quality,model.format)).font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                }
                Spacer(minLength:2)
                Image(systemName:"chevron.up.chevron.down").font(.system(size:11,weight:.semibold)).foregroundStyle(teal)
            }.padding(.horizontal,13).frame(minWidth:135,maxWidth:.infinity,minHeight:46,maxHeight:46).background(ink,in:RoundedRectangle(cornerRadius:13))
        }.buttonStyle(.plain)
         .accessibilityLabel("Kalite, "+qualityName(model.quality,model.format))
         .help(model.hint)
         .popover(isPresented:$showingQuality,arrowEdge:.bottom) {
             VStack(alignment:.leading,spacing:3) {
                 Text(model.format=="mp3" ? "Ses kalitesi":"Çözünürlük").font(.headline).padding(.horizontal,10).padding(.vertical,6)
                 ForEach(model.options,id:\.self){value in
                     Button {
                         model.quality=value
                         showingQuality=false
                     } label:{
                         HStack {
                             Text(qualityName(value,model.format))
                             Spacer()
                             if let size=model.preview?.clip.estimate(model.format,value,model.cut) {
                                 Text(size).font(.caption).foregroundStyle(soft)
                             }
                             if model.quality==value {Image(systemName:"checkmark").foregroundStyle(teal)}
                         }.padding(.horizontal,10).frame(height:32)
                          .background(teal.opacity(model.quality==value ? 0.12:0),in:RoundedRectangle(cornerRadius:7))
                          .contentShape(Rectangle())
                     }.buttonStyle(.plain)
                 }
             }.padding(8).frame(width:model.preview==nil ? 182:256).preferredColorScheme(.dark)
         }
    }
    var entry:some View {
        VStack(spacing:16){
            HStack(spacing:10){
                Image(systemName:"link").foregroundStyle(soft).font(.system(size:16,weight:.medium))
                TextField("Bir veya daha fazla bağlantı yapıştır",text:$model.text,axis:.vertical)
                    .font(.system(size:15)).textFieldStyle(.plain).lineLimit(1...3).focused($focus)
                    .onSubmit{model.add()}.onChange(of:model.text){_,_ in if !model.updating {model.message=""};model.previewLink(0)}
                if !model.text.isEmpty {
                    TinyButton(symbol:"xmark",hint:"Temizle"){model.text="";focus=true}
                }
                Button {
                    if let s=NSPasteboard.general.string(forType:.string) {
                        model.text=s.trimmingCharacters(in:.whitespacesAndNewlines);focus=true
                    } else {model.message="Panoda bağlantı yok."}
                } label: {Text("Yapıştır").fontWeight(.semibold).foregroundStyle(teal).padding(.horizontal,12)
                    .frame(height:32).background(teal.opacity(0.10),in:Capsule())}.buttonStyle(.plain)
            }.padding(.horizontal,14).padding(.vertical,12).background(ink,in:RoundedRectangle(cornerRadius:13))
                .overlay(RoundedRectangle(cornerRadius:13).stroke(focus ? teal.opacity(0.65):.white.opacity(0.14)))
            if !model.links.isEmpty {PreviewCard(model:model)}
            HStack(spacing:12){
                HStack(spacing:3){
                    ForEach(["mp3","mp4"],id:\.self){format in
                        Button {
                            model.format=format
                        } label:{
                            Label(format=="mp3" ? "MP3 Ses":"MP4 Video",systemImage:format=="mp3" ? "music.note":"video")
                                .font(.system(size:13,weight:.semibold)).frame(width:106,height:38)
                                .foregroundStyle(model.format==format ? .white:soft)
                                .background(.white.opacity(model.format==format ? 0.125:0),in:RoundedRectangle(cornerRadius:10))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(4).background(ink,in:RoundedRectangle(cornerRadius:13))
                qualityControl
                Button(action:model.add){
                    HStack(spacing:8){
                        Image(systemName:"arrow.down.to.line")
                        Text(model.cut != nil ? "Bölümü indir":model.links.count>1 ? "İndir (\(model.links.count))":model.busy ? "Sıraya ekle":"İndir")
                    }.font(.system(size:15,weight:.bold)).frame(width:148,height:46).foregroundStyle(ink)
                    .background(hover ? teal.opacity(0.85):teal,in:RoundedRectangle(cornerRadius:13))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).onHover{hover=$0}.keyboardShortcut(.return,modifiers:[.command])
            }
            if model.links.isEmpty {
            HStack(spacing:7) {
                Image(systemName:"info.circle")
                Text(model.hint).lineLimit(2)
                Spacer()
            }.font(.system(size:12)).foregroundStyle(soft)
            }
        }.padding(18).background(panel,in:RoundedRectangle(cornerRadius:21))
         .overlay(RoundedRectangle(cornerRadius:21).stroke(.white.opacity(0.07)))
    }
    var empty:some View {
        VStack(spacing:9){
            HStack(spacing:4) {
                ForEach(Array([5,8,13,6,14,23,14,27,39,22,12,19,32,25,12,7,16,8,4].enumerated()),id:\.offset){i,n in
                    Capsule().fill(teal.opacity(0.3+0.65*Double(n)/39)).frame(width:4,height:CGFloat(n))
                }
            }.frame(height:45)
            Text("İndirmelerin burada görünecek").font(.system(size:15,weight:.medium))
            Text("YouTube, Instagram, TikTok ve daha fazlası").foregroundStyle(soft)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:model.links.isEmpty ? 20:14) {
            top
            if model.editing {
                StudioView(studio:model.studio,store:model)
            } else {
            entry
            if !model.message.isEmpty {
                HStack {
                    Text(model.message).foregroundStyle(teal)
                    Spacer()
                    if !model.updating {TinyButton(symbol:"xmark",hint:"Kapat"){model.message=""}}
                }
            }
            HStack {
                Text("İndirmeler").font(.system(size:17,weight:.semibold))
                if !model.jobs.isEmpty {
                    Text("\(model.jobs.count)").monospacedDigit().foregroundStyle(soft).padding(.horizontal,7).padding(.vertical,2).background(panel,in:Capsule())
                }
                Spacer()
                if model.jobs.contains(where:{$0.state == .complete}){
                    Button("Listeyi temizle"){model.jobs.removeAll{$0.state == .complete};model.save()}.buttonStyle(.plain).foregroundStyle(soft).help("Dosyalar bilgisayarında kalır.")
                }
            }
            if model.jobs.isEmpty && !model.links.isEmpty {
                Spacer(minLength:0)
                Text("İndirmelerin burada görünecek").foregroundStyle(soft).frame(maxWidth:.infinity)
                Spacer(minLength:0)
            } else if model.jobs.isEmpty {empty}
            else {
                ScrollView {
                    LazyVStack(spacing:8) { ForEach(model.jobs){job in Row(model:model,job:job)} }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Divider()
            HStack(spacing:8){
                Image(systemName:"folder")
                Text((model.folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(model.folder)
                Spacer()
                Button("Değiştir…",action:model.choose).buttonStyle(.plain).foregroundStyle(teal)
            }.foregroundStyle(soft).font(.system(size:12))
            }
        }.padding(.horizontal,26).padding(.top,14).padding(.bottom,20)
        .frame(minWidth:640,minHeight:590).background(ink.ignoresSafeArea()).preferredColorScheme(.dark)
        .tint(teal).onAppear {focus=true;NSApp.activate(ignoringOtherApps:true)}
    }
}
class Delegate:NSObject,NSApplicationDelegate {
    let store=Store()
    func applicationDidFinishLaunching(_ notification:Notification) {store.monitor()}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if store.busy || store.studio.running {
            let alert=NSAlert()
            alert.messageText="Bir işlem devam ediyor"
            alert.informativeText="Çıkarsan işlem duracak ve bekleyen bağlantılar sıradan kaldırılacak."
            alert.addButton(withTitle:"Devam et")
            alert.addButton(withTitle:"Çık")
            if alert.runModal() == .alertFirstButtonReturn {return .terminateCancel}
            store.studio.stop();store.shutdown()
        }
        store.stopPreview()
        return .terminateNow
    }
}
extension Store {
    func shutdown(){ if let p=process,p.isRunning {p.interrupt()} }
}
@main struct IndirgecApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body:some Scene {
        Window("indirgec",id:"main"){
            MainView(model:delegate.store)
        }.windowStyle(.hiddenTitleBar).defaultSize(width:690,height:655)
        .windowResizability(.contentMinSize)
        MenuBarExtra("indirgec",systemImage:"arrow.down.to.line.circle") {
            QuickPanel(model:delegate.store)
        }.menuBarExtraStyle(.window)
    }
}
