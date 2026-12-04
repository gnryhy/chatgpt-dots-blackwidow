import AppKit
import ScreenCaptureKit
import CryptoKit
import Vision

/// Both processes use the Mac's monotonic uptime clock. Wall time is for display only.
final class ScreenTiming {
    static var now:Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))/1e9 }
    private let wallOffset=Date().timeIntervalSince1970-ScreenTiming.now
    private var order:[String]=[]
    private var events:[String:[(Double,String)]]=[:]
    private var sequence:[String:Int]=[:]
    private var notes:[String:[(String,String)]]=[:]
    private var next=0
    var onChange:(()->Void)?
    func begin(_ id:String,_ label:String,at time:Double = ScreenTiming.now) {
        if events[id]==nil {
            next+=1;sequence[id]=next;order.append(id);events[id]=[]
            if order.count>40 {let removed=order.removeFirst();events[removed]=nil;sequence[removed]=nil;notes[removed]=nil}
        }
        mark(id,label,at:time)
    }
    /// One diagnosis line per title for a known sample. Callers pass fixed wording, enum labels and numbers only.
    func note(_ id:String,_ title:String,_ text:String) {
        guard events[id] != nil else{return}
        var lines=notes[id] ?? []
        if let index=lines.firstIndex(where:{$0.0==title}) {lines[index].1=text} else {lines.append((title,text))}
        notes[id]=lines
        onChange?()
    }
    func diagnosis(_ id:String)->[String] { (notes[id] ?? []).map {$0.0+": "+$0.1} }
    func mark(_ id:String,_ label:String,at time:Double = ScreenTiming.now) {
        guard events[id] != nil else{return}
        if events[id]!.count>=160 {events[id]!.remove(at:1)}
        events[id]!.append((time,label))
        onChange?()
    }
    func report()->String {
        let format=DateFormatter()
        format.locale=Locale(identifier:"en_US_POSIX");format.dateFormat="HH:mm:ss.SSS"
        var lines=["Yerel saat        Fark (sn)    Toplam (sn)    Olay"]
        for id in order.reversed() {
            let points=(events[id] ?? []).sorted{$0.0<$1.0}
            guard let first=points.first else{continue}
            lines.append("\nÖrnek #"+String(sequence[id] ?? 0))
            let spans=[
                ("Kare yakalama","Ekran yakalama başladı","Yakalama bitti; JPEG dönüşümü başladı"),
                ("JPEG","Yakalama bitti; JPEG dönüşümü başladı","JPEG dönüşümü bitti"),
                ("Webhook","Webhook gönderimi başladı","Webhook HTTP yanıtı"),
                ("Araç çağrısını bekleme","Webhook HTTP yanıtı","Görüntü aracı isteği köprüye geldi"),
                ("Görüntü yanıtı","Görüntü aracı isteği köprüye geldi","Görüntü yanıtı yerel HTTP soketine yazıldı"),
                ("Uzak yorum ve dönüş","Görüntü yanıtı yerel HTTP soketine yazıldı","Skor aracı isteği köprüye geldi"),
                ("Uygulama ve çizim","Skor uygulamaya ulaştı","AppKit ilk tepki karesini çizdi")]
            for (name,start,end) in spans {
                if let a=points.first(where:{$0.1.hasPrefix(start)}),let b=points.first(where:{$0.1.hasPrefix(end) && $0.0>=a.0}) {
                    lines.append("  "+name+String(format:": %.3f sn",b.0-a.0))
                }
            }
            lines += diagnosis(id).map {"  "+$0}
            var previous=first.0
            for (time,label) in points {
                let clock=format.string(from:Date(timeIntervalSince1970:wallOffset+time))
                lines.append(clock+String(format:"    %8.3f    %9.3f    ",time-previous,time-first.0)+label)
                previous=time
            }
        }
        if order.isEmpty {lines.append("\nHenüz örnek alınmadı.")}
        return lines.joined(separator:"\n")
    }
}

/// Retain only exact compressed-frame digests and confirmed scores for this sharing session.
struct RecentScreenScores {
    typealias Score = BridgeUpdate.SampleScore
    private var entries:[(SHA256.Digest,Double,Score)] = []
    mutating func store(_ score:Score, hash:SHA256.Digest, now:Double) {
        entries.removeAll { $0.0 == hash || now-$0.1 >= 300 }
        entries.append((hash,now,score))
        if entries.count > 12 {entries.removeFirst()}
    }
    func get(_ hash:SHA256.Digest, id:String, now:Double)->Score? {
        guard let score=entries.last(where:{$0.0==hash && now-$0.1 < 300})?.2 else{return nil}
        return Score(sample_id:id,activity:score.activity,tone:score.tone,activity_score:score.activity_score,tone_score:score.tone_score)
    }
}

/// How one score turns into an avatar reaction, and why. Report lines carry enum labels and numbers, never received text.
struct ReactionDecision {
    enum Source:String {case local="yerel kod",cache="önbellek",remote="MCP"}
    enum Outcome:Equatable {case idle,hidden,unread,disabled,mood(Int),work}
    static let threshold=0.75
    static let moods=["happy":0,"sad":1,"surprised":2,"curious":5,"thoughtful":6,"embarrassed":8]
    static let tones=["happy":"mutlu","sad":"üzgün","surprised":"şaşkın","curious":"meraklı","thoughtful":"düşünceli","embarrassed":"utanmış","neutral":"nötr"]
    static let activities=["work":"çalışma","other":"diğer"]
    // Truncated, so a printed value reaches the threshold only when the score does.
    static func number(_ value:Double)->String { String(format:"%.3f",(value*1000+1e-6).rounded(.down)/1000) }
    static func arrival(_ score:BridgeUpdate.SampleScore,_ source:Source)->String {
        source.rawValue+" · ton "+(tones[score.tone] ?? "belirsiz")+" "+number(score.tone_score)+" · etkinlik "+(activities[score.activity] ?? "belirsiz")+" "+number(score.activity_score)
    }
    let streak:Int
    let mood:Int?
    let outcome:Outcome
    let tone,activity,result:String
    var working:Bool {streak>=2}
    var state:String {
        switch outcome {
        case .idle: return "Tepki eşiği geçilmedi"
        case .hidden: return "Avatar gizli"
        case .unread: return "Mesaj bildirimi"
        case .disabled: return "Animasyon kapalı"
        case .mood,.work: return "Tepki gösteriliyor"
        }
    }
    init(_ score:BridgeUpdate.SampleScore,streak prior:Int,hidden:Bool,unread:Bool,disabled:Set<Int>) {
        let limit=Self.number(Self.threshold)
        let toneName=Self.tones[score.tone] ?? "belirsiz"
        let candidate=Self.moods[score.tone]
        let mood=score.tone_score >= Self.threshold ? candidate : nil
        let toneCause:String
        if candidate==nil {
            tone=toneName+" "+Self.number(score.tone_score)+" → otomatik duygu animasyonu yok"
            toneCause=toneName+" ton"
        } else if mood==nil {
            tone=toneName+" "+Self.number(score.tone_score)+" < "+limit+" → eşik altı"
            toneCause="duygu eşik altı"
        } else {
            tone=toneName+" "+Self.number(score.tone_score)+" ≥ "+limit+" → duygu seçildi"
            toneCause=""
        }
        let qualifies=score.activity=="work" && score.activity_score >= Self.threshold
        let streak=qualifies ? min(2,prior+1) : 0
        let series="seri "+String(prior)+"/2 → "+String(streak)+"/2"
        let workCause:String
        if score.activity != "work" {
            activity=(Self.activities[score.activity] ?? "belirsiz")+" "+Self.number(score.activity_score)+" → çalışma değil; "+series
            workCause="çalışma değil"
        } else if !qualifies {
            activity="çalışma "+Self.number(score.activity_score)+" < "+limit+" → eşik altı; "+series
            workCause="çalışma eşik altı"
        } else {
            activity="çalışma "+Self.number(score.activity_score)+" ≥ "+limit+" → "+series+(streak<2 ? "; ikinci ardışık sonuç bekleniyor" : "; çalışma seçildi")
            workCause="çalışma "+String(streak)+"/2"
        }
        let working=streak>=2
        let moodOn=mood.map {!disabled.contains($0)} == true
        let workOn=working && !disabled.contains(-1)
        if mood==nil && !working {
            outcome = .idle;result="animasyon yok ("+toneCause+", "+workCause+")"
        } else if hidden {
            outcome = .hidden;result="bastırıldı; avatar gizli"
        } else if unread {
            outcome = .unread;result="bastırıldı; okunmamış mesaj bildirimi öncelikli"
        } else if let mood,moodOn {
            outcome = .mood(mood);result=toneName+" gösteriliyor"+(workOn ? " (çalışma da seçili; duygu öncelikli)" : "")
        } else if workOn {
            outcome = .work;result="çalışma gösteriliyor"+(mood != nil ? " ("+toneName+" animasyonu kullanıcı tarafından kapalı)" : "")
        } else {
            outcome = .disabled
            result="bastırıldı; "+[mood != nil ? toneName : nil,working ? "çalışma" : nil].compactMap {$0}.joined(separator:" ve ")+" animasyonu kullanıcı tarafından kapalı"
        }
        self.streak=streak;self.mood=mood
    }
}

enum LocalCodeScene {
    // Demand several declarations across the page. Isolated captions and toolbar text are insufficient.
    static func matches(_ lines:[(String,CGRect)])->Bool {
        let prefixes=["import ","from ","func ","def ","class ","struct ","enum ","let ","var ","const ","function ","return ","guard ","private func "]
        let matches=lines.filter { line,box in box.width > 0.09 && prefixes.contains(where:line.hasPrefix) }
        guard matches.count >= 5, matches.count*2 >= lines.count,
              let first=matches.map({$0.1.midY}).min(),let last=matches.map({$0.1.midY}).max() else{return false}
        return last-first > 0.23
    }
    static func detect(_ image:CGImage)->Bool {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {try VNImageRequestHandler(cgImage:image).perform([request])} catch {return false}
        return matches((request.results ?? []).compactMap { observation in
            guard let text=observation.topCandidates(1).first,text.confidence >= 0.3 else{return nil}
            return (text.string.trimmingCharacters(in:.whitespaces),observation.boundingBox)
        })
    }
}

@available(macOS 14.0, *)
final class ScreenCompanion: NSObject, SCContentSharingPickerObserver {
    let trace=ScreenTiming()
    private var lastTick:Double?
    var output: ((String,String)->Void)?
    var changed: ((String)->Void)?
    var sharing:((Bool)->Void)?
    var sceneChanged:(()->Void)?
    private var deferredValidation:(()->Void)?
    var refresh:((String,String)->Void)?
    var localResult:((BridgeUpdate.SampleScore,String)->Void)?
    private var refreshing:(signature:[UInt8], hash:SHA256.Digest)?
    private var scores=RecentScreenScores()
    func refreshed(_ id:String) {
        guard pending==id,let frame=refreshing else{return}
        sentSignature=frame.signature;last=frame.hash;refreshing=nil
        trace.mark(id,"Bekleyen isteğin görüntüsü güncellendi")
    }
    func remember(_ score:BridgeUpdate.SampleScore) {
        if let last {scores.store(score,hash:last,now:ScreenTiming.now)}
    }
    var revoked: (()->Void)?
    private var filter: SCContentFilter?
    private var timer: Timer?
    private var epoch = UUID()
    private var last: SHA256.Digest?
    private var skipped = 0
    private var sentSignature:[UInt8] = []
    private(set) var sentAt = 0.0
    private var readAt:Double?
    func markRead(_ id:String) {
        if pending==id && readAt==nil { readAt=ProcessInfo.processInfo.systemUptime }
    }
    var timing:String {
        let total=Int(max(0,ProcessInfo.processInfo.systemUptime-sentAt))
        if let readAt { return "İstek → okuma " + String(Int(max(0,readAt-sentAt))) + " sn · toplam " + String(total) + " sn" }
        return "Toplam " + String(total) + " sn"
    }
    static func different(_ a:[UInt8],_ b:[UInt8]) -> Bool {
        guard !a.isEmpty,a.count==b.count else{return true}
        var changes=0
        for i in stride(from:0,to:a.count,by:4) {
            if (0..<3).contains(where:{abs(Int(a[i+$0])-Int(b[i+$0]))>28}) {changes+=1}
        }
        return Double(changes)/Double(a.count/4)>0.12
    }
    private func signature(_ image:CGImage) -> [UInt8] {
        var pixels=[UInt8](repeating:0,count:32*24*4)
        let ok=pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx=CGContext(data:bytes.baseAddress,width:32,height:24,bitsPerComponent:8,bytesPerRow:128,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:32,height:24))
            return true
        }
        return ok ? pixels : []
    }
    private var capturing = false
    private(set) var pending: String?
    private(set) var enabled = false
    private(set) var testing = false
    func testConnection() {
        stop()
        let id=UUID().uuidString.lowercased()
        trace.begin(id,"Test kartı hazırlığı başladı")
        let card = NSImage(size:NSSize(width:320,height:180),flipped:false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Project plan" as NSString).draw(at:NSPoint(x:20,y:105),withAttributes:[.font:NSFont.boldSystemFont(ofSize:28),.foregroundColor:NSColor.black])
            ("1. Draft   2. Review   3. Test" as NSString).draw(at:NSPoint(x:20,y:65),withAttributes:[.font:NSFont.systemFont(ofSize:18),.foregroundColor:NSColor.black])
            return true
        }
        guard let data = card.tiffRepresentation, let jpeg = NSBitmapImageRep(data:data)?.representation(using:.jpeg,properties:[:]) else { changed?("Test kartı hazırlanamadı"); return }
        testing = true; enabled = true
        trace.mark(id,"Test kartı JPEG hazır")
        sentAt=ProcessInfo.processInfo.systemUptime;readAt=nil
        pending = id; changed?("Test kartı gönderiliyor · İptal")
        output?(id,jpeg.base64EncodedString())
    }
    static let pickerModes: SCContentSharingPickerMode = [.singleDisplay, .singleWindow]
    static let intervals = [15,30,45,60,120,300]
    private(set) var interval = 45
    func setInterval(_ seconds:Int) {
        guard Self.intervals.contains(seconds) else { return }
        interval = seconds
        if enabled && filter != nil { scheduleSampling() }
    }
    private func scheduleSampling() {
        timer?.invalidate()
        lastTick=ScreenTiming.now
        let next = Timer(timeInterval:Double(interval),repeats:true) { [weak self] _ in self?.sample() }
        RunLoop.main.add(next,forMode:.common)
        timer = next
    }
    func selectContent() {
        stop()
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = Self.pickerModes
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        picker.defaultConfiguration = config
        picker.add(self)
        enabled = true
        picker.isActive = true
        picker.present(using:.display)
    }
    func stop() {
        if let pending { trace.mark(pending,"Eşlik durdu; bekleyen örnek kapandı") }
        lastTick=nil;timer?.invalidate(); timer = nil
        if enabled {
            if !testing {
                SCContentSharingPicker.shared.remove(self)
                SCContentSharingPicker.shared.isActive = false
            }
            revoked?()
        }
        deferredValidation=nil;refreshing=nil;scores=RecentScreenScores();sharing?(false)
        testing = false; enabled = false; pending = nil; filter = nil; last = nil
        skipped = 0; epoch = UUID(); capturing = false; sentSignature=[];readAt=nil
        changed?("Ekrana eşlik et…")
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didCancelFor stream:SCStream?) {
        DispatchQueue.main.async { self.stop() }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        DispatchQueue.main.async { self.stop(); self.changed?("Paylaşım seçilemedi · Yeniden dene…") }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didUpdateWith filter:SCContentFilter, for stream:SCStream?) {
        DispatchQueue.main.async {
            guard self.enabled else { return }
            if let old=self.pending {self.trace.mark(old,"Paylaşım seçimi değişti")}
            self.epoch = UUID(); self.pending = nil; self.revoked?(); self.capturing = false
            self.filter = filter; self.last = nil; self.skipped = 0
            self.deferredValidation=nil;self.refreshing=nil;self.scores=RecentScreenScores();self.sharing?(true)
            self.scheduleSampling()
            self.sample()
        }
    }
    func sample() {
        guard !testing else{return}
        let previous=lastTick
        lastTick=ScreenTiming.now
        capture(probe:pending,previous:previous)
    }
    func validateScore(_ id:String, apply:@escaping ()->Void, stale:@escaping ()->Void) {
        guard enabled, pending==id else{trace.note(id,"Geçerlilik","bekleyen örnek kapandı → uygulanmadı");return}
        if capturing {
            trace.mark(id,"Yakalama sürüyor; geçerlilik kontrolü ertelendi")
            deferredValidation = { [weak self] in self?.validateScore(id,apply:apply,stale:stale) };return
        }
        if testing || ProcessInfo.processInfo.systemUptime-sentAt<Double(interval) {
            trace.note(id,"Geçerlilik",testing ? "test kartı → kabul" : "örnekleme aralığı içinde → yeniden yakalamadan kabul")
            apply();return
        }
        capture(check:id, apply:apply, stale:stale)
    }
    private func capture(check:String?=nil,probe:String?=nil,previous:Double?=nil,apply:(()->Void)?=nil,stale:(()->Void)?=nil) {
        guard enabled,!capturing,let filter else{return}
        let started=ProcessInfo.processInfo.systemUptime
        let captureStart=ScreenTiming.now
        let id=UUID().uuidString.lowercased()
        let source=check ?? probe ?? id
        if source==id {
            if let previous {trace.begin(id,"Örnekleme aralığı başlangıcı",at:previous)}
            trace.begin(id,"Örnekleme tetiklendi")
        }
        trace.mark(source,check != nil ? "Güncellik kontrolü: yakalama başladı" : probe != nil ? "Bekleyen örnek: ekran değişimi kontrolü başladı" : "Ekran yakalama başladı",at:captureStart)
        let bounds = filter.contentRect
        guard min(bounds.width,bounds.height)>0 else { stop();return }
        let config = SCStreamConfiguration()
        let scale = min(1,960/max(bounds.width,bounds.height))
        config.width = max(2,Int(bounds.width*scale));config.height = max(2,Int(bounds.height*scale))
        config.showsCursor = false
        let token = epoch
        capturing = true
        SCScreenshotManager.captureImage(contentFilter:filter,configuration:config) { image,_ in
            let captureEnd=ScreenTiming.now
            let jpeg = image.flatMap { NSBitmapImageRep(cgImage:$0).representation(using:.jpeg,properties:[.compressionFactor:0.48]) }
            let encodeEnd=ScreenTiming.now
            DispatchQueue.global(qos:.userInitiated).async {
            let code = check == nil && image.map(LocalCodeScene.detect) == true
            DispatchQueue.main.async {
                self.trace.mark(source,"Yakalama bitti; JPEG dönüşümü başladı",at:captureEnd)
                self.trace.mark(source,"JPEG dönüşümü bitti",at:encodeEnd)
                guard self.enabled, self.epoch == token else { return }
                self.capturing = false
                let deferred=self.deferredValidation
                self.deferredValidation=nil
                defer { deferred?() }
                guard let jpeg, jpeg.count <= 500_000 else { self.trace.mark(source,"Yakalama veya JPEG başarısız"); self.stop(); self.changed?("Yakalama durdu · Yeniden seç…"); return }
                guard let image else{return}
                let signature=self.signature(image)
                let different = Self.different(signature,self.sentSignature)
                let hash=SHA256.hash(data:jpeg)
                let cached=self.scores.get(hash,id:id,now:ScreenTiming.now)
                if check == nil, let score=cached ?? (code ? .init(sample_id:id,activity:"work",tone:"unknown",activity_score:0.85,tone_score:0) : nil) {
                    if let probe {
                        guard self.pending==probe else{return}
                        self.pending=nil;self.refreshing=nil;self.revoked?()
                    }
                    if different && !self.sentSignature.isEmpty {self.sceneChanged?()}
                    self.last=hash;self.sentSignature=signature
                    let kind=cached != nil ? "Önceki yorum" : "Yerel kod tanıma"
                    if source != id {self.trace.begin(id,"Ekran yakalama başladı",at:captureStart)}
                    self.trace.mark(id,kind+" tamamlandı")
                    self.trace.note(id,"Gelen skor",ReactionDecision.arrival(score,cached != nil ? .cache : .local))
                    self.trace.note(id,"Geçerlilik",cached != nil ? "aynı kare bu paylaşımda yorumlanmıştı → kabul" : "bu yakalamada yerel kod tanındı → kabul")
                    self.changed?("Eşlik açık · Yerelde değerlendirildi · Kapat")
                    self.localResult?(score,kind+String(format:" · %.2f sn",ScreenTiming.now-captureStart))
                    return
                }
                if let probe {
                    guard self.pending==probe else{return}
                    if different {self.sceneChanged?()}
                    if different && self.readAt==nil && self.refreshing==nil {
                        self.refreshing=(signature,hash)
                        self.refresh?(probe,jpeg.base64EncodedString())
                    }
                    self.trace.mark(source,"Değişim kontrolü bitti; mevcut istek bekleniyor")
                    return
                }
                if !self.sentSignature.isEmpty && different {self.sceneChanged?()}
                if let check {
                    guard self.pending==check else{return}
                    if !Self.different(signature,self.sentSignature) {
                        self.trace.mark(source,"Güncellik kontrolü bitti")
                        self.trace.note(check,"Geçerlilik","ekran yeniden yakalandı, değişmemiş → kabul")
                        apply?();return
                    }
                    self.trace.mark(source,"Skor eski ekrana ait; uygulanmadı");stale?()
                    self.pending=nil
                }
                if check == nil && hash == self.last && self.skipped < 1 && self.pending == nil { self.skipped += 1; self.trace.mark(source,"Aynı kare; bu tur atlandı");return }
                self.skipped = 0; self.last = hash
                if source != id {
                    self.trace.begin(id,"Ekran yakalama başladı",at:captureStart)
                    self.trace.mark(id,"Yakalama bitti; JPEG dönüşümü başladı",at:captureEnd)
                    self.trace.mark(id,"JPEG dönüşümü bitti",at:encodeEnd)
                }
                self.trace.mark(id,"Yerel kare seçimi bitti")
                self.sentSignature=signature;self.sentAt=started;self.readAt=nil
                self.refreshing=nil;self.pending = id
                self.changed?("Eşlik açık · İstek gönderiliyor · Kapat")
                self.output?(id,jpeg.base64EncodedString())
            }
            }
        }
    }
    func accepts(_ id:String) -> Bool {
        guard enabled, pending == id else { return false }
        pending = nil
        changed?("Eşlik açık · Görüntü yorumlandı · Kapat")
        return true
    }
}
