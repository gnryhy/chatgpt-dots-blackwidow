import AppKit
import QuartzCore

final class Page: NSView { override var isFlipped: Bool { true } }

enum ReceiptMark {
    case sending, sent, delivered, read
    var title: String {
        switch self {
        case .sending: return "Gönderiliyor"
        case .sent: return "Gönderildi"
        case .delivered: return "İletildi"
        case .read: return "Okundu"
        }
    }
    init?(_ message: BridgeUpdate.Message) {
        switch message.status {
        case "answered", "read": self = .read
        case "waiting", "queued", "sent":
            if (message.typing_until ?? 0) > 0 || message.answer != nil { self = .read }
            else if message.status == "waiting" { self = .delivered }
            else { self = message.status == "sent" ? .sent : .sending }
        default: return nil
        }
    }
}

final class ReceiptIcon: NSView {
    var mark = ReceiptMark.sending { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let double = mark == .read || mark == .delivered
        (mark == .read ? NSColor(srgbRed:0.48,green:1,blue:0.66,alpha:1) : NSColor.white).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.55
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        if mark == .sending { path.setLineDash([0.3,2.6], count:2, phase:0) }
        let x:CGFloat = double ? 1 : 5
        path.move(to:NSPoint(x:x,y:6))
        path.line(to:NSPoint(x:x+3.5,y:2.5))
        path.line(to:NSPoint(x:x+11.5,y:11))
        if double {
            path.move(to:NSPoint(x:7,y:4.4))
            path.line(to:NSPoint(x:9,y:2.5))
            path.line(to:NSPoint(x:17,y:11))
        }
        path.stroke()
    }
}

final class Transcript: NSScrollView {
    let page = Page()
    var bubbles: [String:NSTextView] = [:]
    var surfaces: [String:NSView] = [:]
    var receipts: [String:NSTextField] = [:]
    var icons: [String:ReceiptIcon] = [:]
    var dates: [String:NSTextField] = [:]
    var loaded = false
    var earlier:(()->Void)?
    var saveFile:((String,Int)->Void)?
    var fileButtons:[String:NSButton] = [:]
    @objc func saveAttachment(_ button:NSButton) {
        if let key=button.identifier?.rawValue { saveFile?(key,button.tag) }
    }
    override func scrollWheel(with event:NSEvent) {
        super.scrollWheel(with:event)
        if contentView.bounds.minY < 90 { earlier?() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = page
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ messages: [BridgeUpdate.Message], revealLatest: Bool = false, preserveAnchor:Bool = false) {
        let old = contentView.bounds
        let anchor = preserveAnchor ? surfaces.filter { $0.value.frame.maxY > old.minY }.min { $0.value.frame.minY < $1.value.frame.minY }.map { ($0.key,$0.value.frame.minY-old.minY) } : nil
        var files:[String:[String]] = [:]
        var usedFiles=Set<String>()
        let follow = revealLatest || old.maxY >= page.frame.height-8
        var used = Set<String>()
        var shownDates = Set<String>()
        // The clip view can shrink after a long document installs its scroller.
        // Anchor the text column to the outer view from the very first layout.
        let railWidth = max(18,NSScroller.scrollerWidth(for:.regular,scrollerStyle:.legacy)+4,
                            NSScroller.scrollerWidth(for:.regular,scrollerStyle:.overlay)+4)
        let width = max(1,bounds.width-railWidth)
        var y: CGFloat = 8
        let clock = DateFormatter()
        clock.timeStyle = .short
        func stamp(_ seconds: Double?) -> String {
            seconds.map { clock.string(from: Date(timeIntervalSince1970:$0)) } ?? ""
        }
        func line(_ id:String,_ body: String, mine: Bool, detail: String, mark: ReceiptMark?) {
            let font = NSFont.systemFont(ofSize: 15)
            let widest = floor(width*0.78)
            let natural = (body as NSString).size(withAttributes:[.font:font]).width
            let iconSpace: CGFloat = mark == nil ? 0 : 21
            let detailWidth = (detail as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:10)]).width + iconSpace
            let w = min(widest,max(files[id] == nil ? 60 : 160,ceil(max(natural,detailWidth))+24))
            let isNew = bubbles[id] == nil
            used.insert(id)
            let text = bubbles[id] ?? NSTextView(frame:.zero)
            text.isEditable = false
            text.isSelectable = true
            text.drawsBackground = false
            text.font = font
            text.textColor = mine ? .white : .labelColor
            text.wantsLayer = true
            let surface = surfaces[id] ?? NSView()
            if surfaces[id] == nil {
                let paint = CAGradientLayer()
                paint.colors = mine ? [NSColor(srgbRed:0,green:0.48,blue:1,alpha:1).cgColor, NSColor(srgbRed:0,green:0.38,blue:0.8,alpha:1).cgColor] : [NSColor.white.cgColor,NSColor.white.cgColor]
                paint.startPoint = CGPoint(x:0,y:0)
                paint.endPoint = CGPoint(x:1,y:1)
                paint.cornerRadius = 16
                paint.cornerCurve = .continuous
                surface.layer = paint
                surface.wantsLayer = true
                page.addSubview(surface)
                surfaces[id] = surface
            }
            text.textContainerInset = NSSize(width:10,height:7)
            text.textContainer?.lineFragmentPadding = 0
            text.textContainer?.widthTracksTextView = false
            text.textContainer?.containerSize = NSSize(width:w-20,height:1_000_000)
            if text.string != body { text.string = body }
            let container = text.textContainer!
            text.layoutManager!.ensureLayout(for:container)
            let h = ceil(text.layoutManager!.usedRect(for:container).height)+16
            let x = mine ? width-w-5 : 5
            let extra = CGFloat(files[id]?.count ?? 0)*26
            surface.frame = NSRect(x:x,y:y,width:w,height:h+14+extra)
            for (index,mime) in (files[id] ?? []).enumerated() {
                let buttonKey = index==0 ? id : id+"#"+String(index)
                usedFiles.insert(buttonKey)
                let button=fileButtons[buttonKey] ?? NSButton()
                button.tag=index
                button.title = mime.hasPrefix("image/") ? "▧ Görseli kaydet…" : mime.hasPrefix("audio/") ? "♫ Sesi kaydet…" : "▷ Videoyu kaydet…"
                if (files[id]?.count ?? 0)>1 {button.title = String(index+1)+". "+button.title}
                button.identifier = NSUserInterfaceItemIdentifier(id); button.target=self; button.action = #selector(saveAttachment(_:))
                button.frame=NSRect(x:x+6,y:y+h+CGFloat(index)*26,width:w-12,height:24)
                if fileButtons[buttonKey] == nil { page.addSubview(button); fileButtons[buttonKey]=button }
            }
            text.frame = NSRect(x:x,y:y,width:w,height:h)
            if isNew {
                page.addSubview(text)
                bubbles[id] = text
                if loaded && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let appear = CABasicAnimation(keyPath:"opacity")
                    appear.fromValue=0; appear.toValue=1; appear.duration=0.19
                    text.layer?.add(appear,forKey:"arrival")
                    let rise = CABasicAnimation(keyPath:"transform.translation.y")
                    rise.fromValue=8; rise.toValue=0; rise.duration=0.23
                    rise.timingFunction=CAMediaTimingFunction(name:.easeOut)
                    text.layer?.add(rise,forKey:"rise")
                }
            }
            y += h+extra+2
            let meta = receipts[id] ?? NSTextField(labelWithString:detail)
            meta.stringValue = detail
            meta.font = .systemFont(ofSize:10)
            meta.textColor = mine ? .white : .secondaryLabelColor
            meta.alignment = mine ? .right : .left
            meta.frame = NSRect(x:x+10,y:y-4,width:w-20-iconSpace,height:14)
            if receipts[id] == nil { receipts[id]=meta; page.addSubview(meta) }
            if let mark {
                let icon = icons[id] ?? ReceiptIcon()
                icon.frame = NSRect(x:x+w-29,y:y-4,width:18,height:14)
                icon.mark = mark
                icon.toolTip = mark.title
                if icons[id] == nil { icons[id]=icon; page.addSubview(icon) }
            } else { icons.removeValue(forKey:id)?.removeFromSuperview() }
            y += 24
        }
        var timeline:[(time:Double,id:String,body:String,mine:Bool,detail:String,mark:ReceiptMark?)] = []
        for (index,m) in messages.enumerated() {
            let mark = ReceiptMark(m)
            let status = mark?.title ?? (m.status == "failed" ? "Teslim doğrulanamadı" : "Gönderim durdu")
            let sent = m.created ?? Double(index)
            if !m.mediaTypes.isEmpty { files[m.key]=m.mediaTypes }
            if m.side != 1 { timeline.append((sent,m.id+"/me",m.body,true,[stamp(m.created),status].filter{!$0.isEmpty}.joined(separator:" · "),mark)) }
            if let answer=m.answer {
                timeline.append((m.answered_at ?? sent+0.001,m.id+"/reply",answer,false,stamp(m.answered_at),nil))
            }
        }
        for item in timeline.sorted(by:{ $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }) {
            if item.time > 86400 {
                let date = Date(timeIntervalSince1970:item.time)
                let title = Calendar.current.isDateInToday(date) ? "Bugün" : DateFormatter.localizedString(from:date,dateStyle:.medium,timeStyle:.none)
                if shownDates.insert(title).inserted {
                    let day = dates[title] ?? NSTextField(labelWithString:title)
                    day.alignment = .center
                    day.font = .systemFont(ofSize:11,weight:.medium)
                    day.textColor = .secondaryLabelColor
                    day.wantsLayer = true
                    day.layer?.backgroundColor = NSColor(srgbRed:0.88,green:0.86,blue:0.82,alpha:1).cgColor
                    day.layer?.cornerRadius = 9
                    let pill = ceil(day.intrinsicContentSize.width)+22
                    day.frame = NSRect(x:(width-pill)/2,y:y,width:pill,height:18)
                    if dates[title] == nil { dates[title]=day; page.addSubview(day) }
                    y += 25
                }
            }
            line(item.id,item.body,mine:item.mine,detail:item.detail,mark:item.mark)
        }
        for key in Set(fileButtons.keys).subtracting(usedFiles) {fileButtons.removeValue(forKey:key)?.removeFromSuperview()}
        for key in Set(bubbles.keys).subtracting(used) {
            fileButtons.removeValue(forKey:key)?.removeFromSuperview()
            icons.removeValue(forKey:key)?.removeFromSuperview()
            surfaces.removeValue(forKey:key)?.removeFromSuperview()
            bubbles.removeValue(forKey:key)?.removeFromSuperview()
            receipts.removeValue(forKey:key)?.removeFromSuperview()
        }
        for key in Set(dates.keys).subtracting(shownDates) { dates.removeValue(forKey:key)?.removeFromSuperview() }
        loaded = true
        page.frame.size = NSSize(width:width,height:max(y,old.height))
        let anchored = anchor.flatMap { key,offset in surfaces[key].map { $0.frame.minY-offset } }
        contentView.scroll(to:NSPoint(x:0,y:anchored ?? (follow ? max(0,page.frame.height-old.height) : min(old.minY,max(0,page.frame.height-old.height)))))
        reflectScrolledClipView(contentView)
    }
}


final class DraftView: NSTextView {
    var shortcutPasteboard: NSPasteboard?
    func handleEditingShortcut(_ event:NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command,.option,.control,.shift])
        guard modifiers == .command, !hasMarkedText() else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": selectAll(nil)
        case "z":
            breakUndoCoalescing()
            if undoManager?.canUndo == true { undoManager?.undo() }
        case "c","x":
            let range = selectedRange()
            guard range.length > 0 else { return true }
            let board = shortcutPasteboard ?? .general
            board.clearContents()
            if board.setString((string as NSString).substring(with:range),forType:.string),
               event.charactersIgnoringModifiers?.lowercased() == "x" {
                breakUndoCoalescing()
                insertText("",replacementRange:range)
                breakUndoCoalescing()
            }
        case "v":
            if let value = (shortcutPasteboard ?? .general).string(forType:.string) {
                breakUndoCoalescing()
                insertText(value,replacementRange:selectedRange())
                breakUndoCoalescing()
            }
        default: return false
        }
        return true
    }
    var resizeAction: (() -> Void)?
    var submitAction: (() -> Void)?
    override func keyDown(with event:NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
            if event.modifierFlags.contains(.shift) { insertNewlineIgnoringFieldEditor(nil) }
            else { submitAction?() }
        } else { super.keyDown(with:event) }
    }
    func caretRect() -> NSRect? {
        let range = selectedRange()
        guard range.length == 0, !hasMarkedText(), let window = window,
              let manager = layoutManager, let container = textContainer else { return nil }
        manager.ensureLayout(for: container)
        let screenRect = firstRect(forCharacterRange:range, actualRange:nil)
        var rect = convert(window.convertFromScreen(screenRect), from:nil)
        if rect.height <= 0 || !bounds.intersects(rect.insetBy(dx:-1,dy:0)) {
            guard string.isEmpty || (range.location == (string as NSString).length && string.hasSuffix("\n")) else { return nil }
            rect = manager.extraLineFragmentRect.offsetBy(dx:textContainerOrigin.x + container.lineFragmentPadding,dy:textContainerOrigin.y)
            rect.size.height = max(rect.height, manager.defaultLineHeight(for:font ?? .systemFont(ofSize:14)))
        }
        rect.size.width = 1.7
        return rect
    }

    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            ("Mesaj yaz…" as NSString).draw(at:NSPoint(x:8,y:2),withAttributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:NSColor.placeholderTextColor])
        }
        if window?.isKeyWindow == true, window?.firstResponder === self, let rect = caretRect() {
            insertionPointColor.setFill()
            rect.fill()
        }
    }
    override func didChangeText() { super.didChangeText(); needsDisplay=true; resizeAction?() }
}
