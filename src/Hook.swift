import SwiftUI
import AppKit
import AVFoundation

// A single, transparent, output-resolution title is shared by preview and export.
struct HookImage {
    let bitmap: NSBitmapImageRep
    let image: CGImage
    let width: Int
    let height: Int
    let text: String
    let scale: Double

    init?(_ text:String, width:Int, height:Int, scale:Double) {
        let words=text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else{return nil}
        self.text=text; self.width=width; self.height=height; self.scale=scale
        let padding=ceil(Double(width)*0.012)
        let maxWidth=Double(width)*0.9
        let maxHeight=Double(height)*0.34
        var size=Double(width)*0.042*scale
        var attrs=[NSAttributedString.Key:Any]()
        var lines=[String]()
        var lineHeight=0.0
        var contentWidth=0.0
        func measure(_ s:String)->Double {(s as NSString).size(withAttributes:attrs).width}
        repeat {
            let font=NSFont(name:"Arial-BoldMT",size:size) ?? NSFont.boldSystemFont(ofSize:size)
            attrs=[.font:font,.foregroundColor:NSColor.white]
            lineHeight=ceil(font.ascender-font.descender+font.leading+size*0.06)
            lines=[]
            var line=""
            for word in words {
                let next=line.isEmpty ? word:line+" "+word
                if !line.isEmpty && measure(next)>maxWidth {
                    lines.append(line);line=word
                } else {line=next}
            }
            lines.append(line)
            contentWidth=lines.map(measure).max() ?? 0
            if (contentWidth<=maxWidth && lineHeight*Double(lines.count)<=maxHeight) || size<=5 {break}
            size*=0.94
        } while true
        let w=Int(ceil(contentWidth+2*padding)),h=Int(lineHeight)*lines.count+2*Int(padding)
        guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context=NSGraphicsContext(bitmapImageRep:rep) else{return nil}
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=context
        context.cgContext.clear(CGRect(x:0,y:0,width:w,height:h))
        let shadow=NSShadow()
        shadow.shadowColor=NSColor.black.withAlphaComponent(0.85)
        shadow.shadowBlurRadius=padding*0.45
        shadow.shadowOffset=NSSize(width:0,height:-padding*0.25)
        shadow.set()
        for (index,line) in lines.enumerated() {
            let origin=NSPoint(x:(Double(w)-measure(line))/2,y:padding+Double(lines.count-index-1)*lineHeight)
            (line as NSString).draw(at:origin,withAttributes:attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let cg=rep.cgImage else{return nil}
        bitmap=rep;image=cg
    }
    func origin(x:Double,y:Double)->(Int,Int) {
        let left=Double(width-image.width)*min(1,max(0,x))
        let top=min(Double(height-image.height),max(0,Double(height)*y-Double(image.height)/2))
        return (max(0,Int(left.rounded())),max(0,Int(top.rounded())))
    }
}

enum Hooks {
    static let presets=[
        "idk what they put into this song but i'm OBSESSED.",
        "this song is dangerously addictive",
        "you, finally dancing again.",
        "this still feels as good as the day i made it",
        "came to save your winter with this song",
        "putting yourself over anyone else",
        "can't get this outta my head"
    ]
    static func key(_ text:String)->String {
        text.lowercased().split(whereSeparator:{!$0.isLetter && !$0.isNumber}).joined(separator:" ")
    }
    static func additions(_ text:String,existing:[String])->[String] {
        var known=Set(existing.map(key))
        return text.split(whereSeparator:{$0.isNewline}).compactMap {raw in
            let value=raw.trimmingCharacters(in:.whitespaces)
            let k=key(value)
            guard !k.isEmpty,value.count<=150,known.insert(k).inserted else{return nil}
            return value
        }
    }
    // Simple keyword suggestions, using only the current song name and lyrics.
    static func suggestion(_ list:[String],source:String)->String? {
        let topics=[["dance","dancing","club","party","groove","dans","rave"],
                    ["winter","snow","cold","december","kış","kar"],
                    ["addictive","obsessed","repeat","again","loop","tekrar"],
                    ["yourself","myself","alone","kendim","self"],
                    ["head","mind","think","aklımda"],
                    ["day","remember","memories","yesterday","nostalgia","anı"]]
        let ignore:Set<String>=["this","that","they","with","what","from","then","your","into","song","only","have","when","just","like","there","over","good"]
        func terms(_ s:String)->Set<String> {Set(key(s).split(separator:" ").map(String.init).filter{$0.count>=3}).subtracting(ignore)}
        let input=terms(source)
        var best=0,choice:String?
        for hook in list {
            let words=terms(hook)
            var score=2*input.intersection(words).count
            for topic in topics where !words.isDisjoint(with:topic) && !input.isDisjoint(with:topic) {score+=1}
            if score>best {best=score;choice=hook}
        }
        return choice
    }
}

struct HookPicker:View {
    @ObservedObject var studio:Studio
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var adding=false
    @State private var batch=""
    @State private var remove:String?
    private var all:[String] {studio.savedHooks+Hooks.presets}
    private var additions:[String] {Hooks.additions(batch,existing:all)}
    private var filtered:[String] {all.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}}
    private var suggested:String? {
        let name=(studio.audioFile ?? studio.file)?.deletingPathExtension().lastPathComponent ?? ""
        return Hooks.suggestion(all,source:name+" "+studio.cues.map(\.text).joined(separator:" "))
    }
    private func choose(_ text:String){studio.heading=text;dismiss()}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack {
                Text(adding ? "Hook ekle":"Hook arşivi").font(.title2.bold())
                Spacer()
                if !adding {
                    Button {batch=studio.heading;adding=true} label:{Label("Ekle",systemImage:"plus")}
                    Button("Kapat"){dismiss()}.keyboardShortcut(.cancelAction)
                }
            }
            if adding {
                Text("Her satıra bir başlık yaz veya topluca yapıştır. En fazla 150 karakterlik yeni başlıklar Mac’inde saklanır.")
                    .foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
                TextEditor(text:$batch).scrollContentBackground(.hidden).padding(10)
                    .background(ink,in:RoundedRectangle(cornerRadius:10)).accessibilityLabel("Yeni hooklar")
                HStack {
                    Text("\(additions.count) yeni başlık").foregroundStyle(soft)
                    Spacer()
                    Button("Vazgeç"){adding=false}.keyboardShortcut(.cancelAction)
                    Button("Arşive ekle"){
                        studio.savedHooks=additions+studio.savedHooks
                        adding=false;query=""
                    }.disabled(additions.isEmpty).keyboardShortcut(.defaultAction)
                }
            } else {
                HStack {
                    TextField("Hook ara",text:$query).textFieldStyle(.roundedBorder)
                    Button {if let next=all.filter({$0 != studio.heading}).randomElement(){choose(next)}} label:{
                        Label("Rastgele",systemImage:"shuffle")
                    }
                }
                if query.isEmpty,let match=suggested {
                    Button {choose(match)} label:{
                        VStack(alignment:.leading,spacing:4) {
                            Text("Şarkı adı ve sözlerden öneri").foregroundStyle(teal).font(.caption.bold())
                            Text(match).multilineTextAlignment(.leading)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
                        .background(teal.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                    }.buttonStyle(.plain)
                }
                ScrollView {
                    LazyVStack(spacing:5){
                        ForEach(filtered,id:\.self){text in
                            HStack {
                                Button {choose(text)} label:{
                                    HStack {
                                        Text(text).multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                                        if studio.heading==text {Image(systemName:"checkmark").foregroundStyle(teal)}
                                    }.padding(10).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if !Hooks.presets.contains(text) {
                                    Button {remove=text} label:{Image(systemName:"trash").foregroundStyle(soft)}
                                        .buttonStyle(.plain).padding(.trailing,10).help("Arşivden kaldır")
                                }
                            }.background(ink,in:RoundedRectangle(cornerRadius:9))
                        }
                        if filtered.isEmpty {Text("Eşleşen başlık yok.").foregroundStyle(soft).padding()}
                    }
                }
                Text("Bir başlığa tıkla, sonra videona göre düzenle.").font(.caption).foregroundStyle(soft)
            }
        }.padding(20).frame(width:480,height:444).background(panel)
        .alert("Başlık arşivden kaldırılsın mı?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}})){
            Button("Vazgeç",role:.cancel){}
            Button("Kaldır",role:.destructive){if let text=remove {studio.savedHooks.removeAll{$0==text}}}
        } message:{Text(remove ?? "")}
    }
}

struct HookControls:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            Text("Üst başlık").font(.headline)
            row("Boyut",$studio.hookSize,0.60...1.8)
            row("Dikey",Binding(get:{studio.titleY},set:{studio.hookY=$0}),0...1)
            row("Yatay",$studio.hookX,0...1)
            HStack {
                Button("Sıfırla"){studio.resetHook()}
                Spacer()
                Button("Üst"){studio.hookY=nil}
                Button("Orta"){studio.hookY=0.5}
                Button("Alt"){studio.hookY=0.85}
            }
        }.padding(16).frame(width:320)
    }
    private func row(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>)->some View {
        HStack {
            Text(label).frame(width:45,alignment:.leading)
            Slider(value:value,in:range).accessibilityLabel("Başlık "+label)
            Text("\(Int((value.wrappedValue*100).rounded()))%").monospacedDigit().frame(width:42,alignment:.trailing)
        }
    }
}

// Source-relative filmstrip. Decoding is limited to small images and runs
// only when a new clip appears, never on the playhead's 30 Hz updates.
struct ClipFrames:View {
    @ObservedObject var studio:Studio
    let url:URL
    @State private var frames:[Int:CGImage]=[:]
    @State private var grab:Double?
    private let count=11
    private func decode() async {
        frames=[:]
        let source=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        source.appliesPreferredTrackTransform=true
        source.maximumSize=CGSize(width:220,height:180)
        let length=studio.total
        let tolerance=CMTime(seconds:min(0.2,length/Double(count*3)),preferredTimescale:600)
        source.requestedTimeToleranceBefore=tolerance
        source.requestedTimeToleranceAfter=tolerance
        for i in 0..<count {
            if Task.isCancelled {return}
            let t=length*(Double(i)+0.5)/Double(count)
            if let result=try? await source.image(at:CMTime(seconds:t,preferredTimescale:600)),
               !Task.isCancelled,studio.file==url {frames[i]=result.image}
        }
    }
    var body:some View {
        GeometryReader {g in
            let w=max(1,g.size.width),h=g.size.height
            let length=max(0.1,studio.total)
            let span=max(5,w*studio.duration/length)
            let left=min(w-span,max(0,w*studio.shownStart/length))
            ZStack(alignment:.leading){
                HStack(spacing:0){
                    ForEach(0..<count,id:\.self){i in
                        ZStack {
                            Color.white.opacity(i%2==0 ? 0.08:0.04)
                            if let image=frames[i] {
                                Image(decorative:image,scale:1).resizable().scaledToFill()
                            }
                        }.frame(width:w/Double(count),height:h).clipped()
                    }
                }
                Color.black.opacity(0.57).frame(width:left)
                Color.black.opacity(0.57).frame(width:max(0,w-left-span)).offset(x:left+span)
                RoundedRectangle(cornerRadius:5).strokeBorder(teal,lineWidth:2.5)
                    .frame(width:span).offset(x:left)
                Rectangle().fill(.white).frame(width:2,height:max(1,h-6))
                    .shadow(radius:1).offset(x:min(w-2,max(0,(studio.shownStart+studio.time)*w/length)))
            }.frame(width:w,height:h).clipShape(RoundedRectangle(cornerRadius:5))
             .contentShape(Rectangle())
             .gesture(DragGesture(minimumDistance:0).onChanged {value in
                let start=value.startLocation.x/w*length
                if grab==nil {
                    grab=(start>=studio.from && start<=studio.until) ? start-studio.from:studio.time
                }
                studio.slide(to:value.location.x/w*length-(grab ?? 0))
             }.onEnded {value in
                if abs(value.translation.width)<2 {
                    studio.slide(to:value.location.x/w*length-studio.time)
                }
                studio.finishSlide()
                grab=nil
             })
        }.frame(height:36).task(id:url){await decode()}
         .help("Kareye tıkla veya seçimi sürükle. Beyaz çizgi önizlemedeki anı gösterir.")
         .accessibilityElement(children:.ignore).accessibilityLabel("Video kareleri")
         .accessibilityValue("\(frames.count) kare")
    }
}
