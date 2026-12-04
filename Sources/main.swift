import AppKit
import UniformTypeIdentifiers
import CryptoKit
import Carbon
import UserNotifications

private let ink = NSColor(srgbRed: 0.067, green: 0.106, blue: 0.129, alpha: 1)
private let accent = NSColor(srgbRed: 0, green: 0.45, blue: 0.95, alpha: 1)
private let paper = NSColor(srgbRed: 0.937, green: 0.918, blue: 0.886, alpha: 1)

final class TypingDots: NSView {
    var phase = 0
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 13, yRadius: 13).fill()
        for i in 0..<3 {
            let wave = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : max(0, sin(Double(phase-i)*0.8))
            NSColor(calibratedWhite: 0.50, alpha: 0.75+0.25*wave).setFill()
            NSBezierPath(ovalIn: NSRect(x:12+11*i, y:9+Int(4*wave), width:7, height:7)).fill()
        }
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if let draft = firstResponder as? DraftView, draft.handleEditingShortcut(event) { return true }
        return super.performKeyEquivalent(with:event)
    }
}

final class DestinationSurface: NSView {
    var choose: ((NSPoint) -> Void)?
    var cancel: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with event: NSEvent) {
        if let window { choose?(window.convertPoint(toScreen: event.locationInWindow)) }
    }
    override func rightMouseDown(with event: NSEvent) { cancel?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { cancel?() }
    }
}

enum MotionMode: String, CaseIterable {
    case fixed = "Sabit dur", roam = "Gezin", peek = "Kenardan bak", hidden = "Gizlen"
}

final class Bubble: NSView {
    var footerHeight: CGFloat = 58
    var tailOnLeft = false
    var tailY: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if tailOnLeft { let t = NSAffineTransform(); t.translateX(by: bounds.width, yBy: 0); t.scaleX(by: -1, yBy: 1); t.concat() }
        let card = NSRect(x: 1, y: 1, width: bounds.width - 15, height: bounds.height - 2)
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: card.maxX-2, y: tailY+2))
        tail.line(to: NSPoint(x: bounds.maxX-1, y: tailY+18))
        tail.line(to: NSPoint(x: card.maxX-2, y: tailY+19))
        tail.close()
        paper.setFill()
        tail.fill()
        let outline = NSBezierPath(roundedRect: card, xRadius: 22, yRadius: 22)
        outline.fill()
        outline.addClip()
        NSColor.black.withAlphaComponent(0.055).setFill()
        for x in stride(from: 10.0, to: card.maxX, by: 18.0) {
            for y in stride(from: 12.0, to: card.maxY, by: 18.0) {
                NSBezierPath(ovalIn: NSRect(x:x,y:y,width:1.5,height:1.5)).fill()
            }
        }
        NSColor.white.withAlphaComponent(0.82).setFill()
        NSRect(x:card.minX,y:card.maxY-64,width:card.width,height:65).fill()
        NSRect(x:card.minX,y:card.minY,width:card.width,height:footerHeight).fill()
    }
}

func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    return field
}

final class GrappleCable: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let cable = NSBezierPath()
        cable.move(to: NSPoint(x:1,y:0))
        cable.line(to: NSPoint(x:bounds.width-5,y:bounds.height-4))
        cable.line(to: NSPoint(x:bounds.width-1,y:bounds.height-1))
        cable.line(to: NSPoint(x:bounds.width-1,y:bounds.height-5))
        cable.lineWidth = 1.5
        NSColor(srgbRed:0.29,green:0.34,blue:0.40,alpha:0.95).setStroke()
        cable.stroke()
    }
}

final class AvatarButton: NSButton {
    var afterFrame:((NSImage?)->Void)?
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        afterFrame?(image)
    }
    var movableAnchor: (() -> NSPoint?)?
    var place: ((NSPoint, NSPoint) -> Void)?
    private var press: (cursor: NSPoint, anchor: NSPoint)?
    private var dragged = false

    private func screenPoint(_ event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }
    override func mouseDown(with event: NSEvent) {
        guard let anchor = movableAnchor?() else { super.mouseDown(with: event); return }
        press = (screenPoint(event), anchor)
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let press else { super.mouseDragged(with: event); return }
        let cursor = screenPoint(event)
        let dx = cursor.x-press.cursor.x, dy = cursor.y-press.cursor.y
        guard dragged || hypot(dx,dy) >= 4 else { return }
        dragged = true
        place?(NSPoint(x:press.anchor.x+dx,y:press.anchor.y+dy), cursor)
    }
    override func mouseUp(with event: NSEvent) {
        guard press != nil else { super.mouseUp(with: event); return }
        press = nil
        if !dragged { performClick(nil) }
        dragged = false
    }
}

final class Companion: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    let root = NSView(), bubble = Bubble(), badge = AvatarButton()
    let name = label("Natasha", size: 14, weight: .semibold, color: accent)
    let demo = label("Bağlanıyor", size: 11, weight: .regular, color: .darkGray)
    let userLine = label("", size: 12, weight: .regular, color: .darkGray)
    let reply = label("Buradayım. Nereden devam edelim?", size: 19, weight: .medium, color: ink)
    let draftScroll = NSScrollView()
    let input = DraftView(), composer = NSView(), send = NSButton()
    let frames: [NSImage]
    let testMode: Bool
    var expanded = false
    var timer: Timer?, monitor: Any?, hotkey: EventHotKeyRef?, handler: EventHandlerRef?
    var index = 0
    let bridge = BubbleBridge()
    var paired = false
    var sendingID: String?
    var submittedText = ""


    init(frames: [NSImage], testMode: Bool) {
        self.frames = frames
        self.testMode = testMode
        super.init()
    }

    let typingLine = TypingDots()
    let portrait = NSImageView()
    let options = NSButton()
    let divider = NSBox()
    @objc func optionsMenu() {
        badge.menu?.popUp(positioning:nil,at:NSPoint(x:0,y:options.bounds.minY),in:options)
    }
    @objc func pairHelp() {
        let alert=NSAlert()
        alert.messageText = paired ? "Natasha eşleşmiş" : "Sohbeti bir kez eşleştir"
        alert.informativeText = paired ? "Bu uygulama açılışta kayıtlı sohbeti kullanır." : "Eklentiyi mevcut Natasha sohbetinde seç. Eşleştirme cümlesini kopyalayıp o sohbete gönder."
        if !paired { alert.addButton(withTitle:"Cümleyi kopyala") }
        alert.addButton(withTitle:"Tamam")
        if alert.runModal() == .alertFirstButtonReturn && !paired { try? bridge.requestPairingText() }
    }
    let transcript = Transcript(frame:.zero)
    var rows: [BridgeUpdate.Message] = []
    var latest:[BridgeUpdate.Message] = []
    var hasEarlier = false, latestHasEarlier = false, browsed = false
    var pageRequest:String?
    let retentionMenu = NSMenu(title:"Sohbet geçmişini sakla")
    let attach = NSButton()
    struct DraftAttachment { let name:String, mime:String, data:Data }
    var draftFiles:[DraftAttachment] = []
    let footerDock = NSView()
    let attachmentList = NSScrollView()
    let attachmentRows = Page()
    var exports:[String:URL] = [:]
    let formats = ["jpg":"image/jpeg","jpeg":"image/jpeg","png":"image/png","wav":"audio/wav","mp3":"audio/mpeg","mp4":"video/mp4"]
    func problem(_ text:String) {
        let alert=NSAlert(); alert.messageText=text; alert.runModal()
    }
    @objc func chooseRetention(_ item:NSMenuItem) {
        try? bridge.screen(["action":"previewRetention","days":String(item.tag)])
    }
    func fetchEarlier() {
        guard expanded, hasEarlier, pageRequest == nil, let first=rows.first else { return }
        let id=UUID().uuidString
        pageRequest=id
        do { try bridge.screen(["action":"history","before":first.id,"side":String(first.side ?? 0),"request":id]) }
        catch { pageRequest=nil }
    }
    func mergeHistory(_ old:[BridgeUpdate.Message], _ new:[BridgeUpdate.Message]) -> [BridgeUpdate.Message] {
        var unique=[String:BridgeUpdate.Message]()
        for row in old+new { unique[row.key]=row }
        return unique.values.sorted { $0.stamp == $1.stamp ? ($0.id,$0.side ?? 0)<($1.id,$1.side ?? 0) : $0.stamp<$1.stamp }
    }
    @objc func attachFile() {
        guard sendingID == nil else { return }
        let panel=NSOpenPanel()
        panel.allowsMultipleSelection=true
        panel.allowedContentTypes=formats.keys.compactMap { UTType(filenameExtension:$0) }
        guard panel.runModal() == .OK else {return}
        guard draftFiles.count+panel.urls.count<=10 else {problem("Bir mesaja en fazla 10 dosya eklenebilir.");return}
        var additions=[DraftAttachment]()
        var bytes=draftFiles.reduce(0){$0+$1.data.count}
        for url in panel.urls {
            guard let mime=formats[url.pathExtension.lowercased()],let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                  size>0,size<=8*1024*1024-bytes,let data=try? Data(contentsOf:url),data.count<=8*1024*1024-bytes else {
                problem("Seçilen dosyalar okunamadı veya toplam 8 MB sınırını aşıyor.");return
            }
            additions.append(DraftAttachment(name:url.lastPathComponent,mime:mime,data:data));bytes+=data.count
        }
        draftFiles.append(contentsOf:additions);refreshAttachments()
        if let last=attachmentRows.subviews.last { attachmentRows.scrollToVisible(last.frame) }
    }
    @objc func removeAttachment(_ button:NSButton) {
        guard sendingID==nil,draftFiles.indices.contains(button.tag) else{return}
        draftFiles.remove(at:button.tag);refreshAttachments()
    }
    func clearAttachment() {draftFiles.removeAll();refreshAttachments()}
    func refreshAttachments() {
        attachmentRows.subviews.forEach{$0.removeFromSuperview()}
        for (i,file) in draftFiles.enumerated() {
            let label=NSTextField(labelWithString:file.name)
            label.lineBreakMode = .byTruncatingMiddle;label.toolTip=file.name
            let remove=NSButton(title:"×",target:self,action:#selector(removeAttachment(_:)))
            remove.tag=i;remove.isBordered=false;remove.setAccessibilityLabel(file.name+" ekini kaldır")
            attachmentRows.addSubview(label);attachmentRows.addSubview(remove)
        }
        if expanded {layout(expand:true)}
    }
    func saveAttachment(_ key:String,_ index:Int) {
        guard let row=rows.first(where:{$0.key==key}),row.mediaTypes.indices.contains(index) else{return}
        let mime=row.mediaTypes[index]
        let panel=NSSavePanel()
        guard let ext=formats.keys.sorted().first(where:{formats[$0]==mime}) else {return}
        panel.nameFieldStringValue="Natasha."+ext
        if let type=UTType(filenameExtension:ext) {panel.allowedContentTypes=[type]}
        guard panel.runModal() == .OK,let url=panel.url else{return}
        let req=UUID().uuidString;exports[req]=url
        do { try bridge.screen(["action":"export","id":row.id,"side":String(row.side ?? 0),"pos":String(index),"request":req]) }
        catch { exports[req]=nil;problem("Ek alınamadı.") }
    }
    var knownAnswers: Set<String>?
    var unread = false
    var ticks = 0
    let scaleChoices = [1.0, 1.25, 1.5, 1.75, 2.0]
    var avatarScale = 2.0
    var avatarSize: NSSize { NSSize(width: 80*avatarScale, height: 116*avatarScale) }
    let sizeMenu = NSMenu(title:"Avatar boyu")
    @objc func chooseSize(_ item: NSMenuItem) {
        guard scaleChoices.indices.contains(item.tag) else { return }
        avatarScale = scaleChoices[item.tag]
        if !testMode { UserDefaults.standard.set(avatarScale, forKey:"avatarScale") }
        for choice in sizeMenu.items { choice.state = choice.tag == item.tag ? .on : .off }
        if let target = destination { destination = confined(target) }
        layout(expand:expanded)
        if expanded { transcript.display(rows) }
    }
    var anchor: NSPoint?
    var destination: NSPoint?
    var pauseTicks = 0
    var pickers: [NSPanel] = []
    var mode = MotionMode.fixed
    var destinationScreen: NSScreen?
    var area: NSRect {
        let screen = destinationScreen ?? anchor.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } } ?? NSScreen.main
        return (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 640)).insetBy(dx: 8, dy: 8)
    }
    func confined(_ point: NSPoint) -> NSPoint {
        let a = area.insetBy(dx: avatarSize.width/2, dy: avatarSize.height/2)
        return NSPoint(x: min(max(a.minX, point.x), a.maxX), y: min(max(a.minY, point.y), a.maxY))
    }
    func endPicking() {
        pickers.forEach { $0.orderOut(nil) }
        pickers.removeAll()
    }
    @objc func pickLocation() {
        guard !screenOnly else {return}
        collapse()
        endPicking()
        for screen in NSScreen.screens {
            let window = FloatingPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .popUpMenu
            window.isOpaque = false
            window.backgroundColor = NSColor.black.withAlphaComponent(0.10)
            let surface = DestinationSurface(frame: NSRect(origin: .zero, size: screen.frame.size))
            window.contentView = surface
            let hint = label("Hedefi tıkla   ·   Esc ile vazgeç", size: 19, weight: .semibold, color: .white)
            hint.drawsBackground = true
            hint.backgroundColor = .darkGray
            hint.sizeToFit()
            hint.setFrameOrigin(NSPoint(x: surface.bounds.midX-hint.frame.width/2, y: surface.bounds.midY+48))
            surface.addSubview(hint)
            surface.choose = { [weak self] point in self?.endPicking(); self?.go(to: point, on: screen) }
            surface.cancel = { [weak self] in self?.endPicking() }
            pickers.append(window)
            window.orderFrontRegardless()
            window.makeFirstResponder(surface)
        }
        NSApp.activate(ignoringOtherApps: true)
        pickers.first?.makeKey()
    }
    func applicationDidResignActive(_ notification: Notification) { endPicking() }
    func go(to point: NSPoint, on screen: NSScreen?) {
        guard !screenOnly else {return}
        setMode(.fixed)
        destinationScreen = screen
        runsToTarget = true
        destination = confined(point)
    }
    @objc func chooseMode(_ item: NSMenuItem) {
        if let value = item.representedObject as? String, let selected = MotionMode(rawValue: value) { setMode(selected) }
    }
    func setMode(_ selected: MotionMode) {
        selectedMood = nil
        runsToTarget = false
        gaitTime = 0
        resetLeisure()
        mode = selected
        destination = nil
        verticalStart = nil
        destinationScreen = nil
        pauseTicks = 0
        ticks = 0
        if !testMode { UserDefaults.standard.set(mode.rawValue, forKey: "motionMode") }
        for item in badge.menu?.items ?? [] { item.state = (item.representedObject as? String) == mode.rawValue ? .on : .off }
        collapse()
        if selected == .hidden { panel.orderOut(nil) }
    }
    func stepMotion(horizontalOnly: Bool = false, smoothDrop: Bool = false) {
        guard !screenOnly, !expanded, mode != .hidden, pickers.isEmpty else { return }
        if horizontalOnly && (destination == nil || destination?.x == anchor?.x) { return }
        if mode == .peek { layout(expand: false); return }
        guard let point = anchor else { return }
        if destination == nil && mode == .roam && !unread {
            if pauseTicks > 0 { pauseTicks -= 1; return }
            let a = area.insetBy(dx: avatarSize.width/2, dy: avatarSize.height/2)
            runsToTarget = Int.random(in:0..<5) == 0
            gaitTime = 0
            destination = NSPoint(x: .random(in: a.minX...a.maxX), y: .random(in: a.minY...a.maxY))
        }
        guard let target = destination, !unread || mode == .fixed else { updateCable(expand:false); return }
        let dx = target.x-point.x
        if dx != 0 {
            guard horizontalOnly || testMode else { return }
            let cycle = runsToTarget ? (dx < 0 ? runningLeft : running) : (dx < 0 ? walkingLeft : walking)
            let fps = runsToTarget ? 10.0 : 24.0/1.20
            let step = runsToTarget ? 180.0*avatarScale/30 : (92.0/(1.20*0.60))*min(avatarSize.width/242,avatarSize.height/350)/30
            if !cycle.isEmpty { badge.image = cycle[Int(gaitTime*fps) % cycle.count] }
            gaitTime += 1.0/30
            anchor = NSPoint(x: abs(dx) <= step ? target.x : point.x + (dx < 0 ? -step : step), y:point.y)
        } else if target.y != point.y || verticalStart != nil {
            if verticalStart == nil { verticalStart = point.y; verticalTick = 0 }
            let start = verticalStart!
            let dy = target.y-start
            let tumble = dy < -90
            if tumble && !testMode && !smoothDrop { return }
            let travelTicks = max(tumble ? 5 : 4, min(12, Int(ceil(abs(dy)/58)))) * (tumble ? 5 : 1)
            let progress = min(1, Double(verticalTick)/Double(travelTicks))
            let eased = tumble ? progress*progress : progress*progress*(3-2*progress)
            let y = progress == 1 ? target.y : start+dy*eased
            anchor = NSPoint(x:target.x,y:y)
            if tumble && drop.count == 5 {
                badge.image = drop[min(drop.count-1,Int(progress*Double(drop.count-1)))]
            } else if let zipPose {
                badge.image = zipPose
            }
            verticalTick += 1
            if verticalTick > travelTicks + (tumble ? 10 : 0) { verticalStart = nil }
        }
        if anchor == target && verticalStart == nil {
            destination = nil
            destinationScreen = nil
            pauseTicks = Int.random(in: 16...54)
        }
        layout(expand: false)
    }
    lazy var cablePanel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = GrappleCable()
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        return window
    }()
    func updateCable(expand: Bool) {
        guard !expand, let start = verticalStart, let target = destination,
              target.y-start >= -90, !unread || mode == .fixed, let pos = anchor else {
            if cablePanel.isVisible { cablePanel.orderOut(nil) }
            return
        }
        // The 192 × 208 sprite is aspect-fitted to the button's width.
        let scale = min(avatarSize.width/192, avatarSize.height/208)
        let bottom = pos.y + (104-6)*scale
        let top = max(target.y,start) + (104-6)*scale + 4
        cablePanel.setFrame(NSRect(x:pos.x+(146-96)*scale-1,y:bottom,width:10,height:max(4,top-bottom)),display:true)
        if !testMode && !cablePanel.isVisible { cablePanel.orderFrontRegardless() }
    }
    var verticalStart: CGFloat?
    var verticalTick = 0
    lazy var drop = poses("Classic/4",count:5)
    lazy var zipPose = poses("Zip", count: 1).first
    var tunnelOnline = false
    lazy var waving = poses("Classic/3",count:4)
    lazy var phone = poses("Phone")
    lazy var walking = poses("Walk", count: 24)
    lazy var running = poses("Run", count: 4)
    lazy var runningLeft = mirrored(running)
    lazy var walkingLeft = mirrored(walking)
    func mirrored(_ sequence: [NSImage]) -> [NSImage] { sequence.map { frame in
        NSImage(size: frame.size, flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let transform = NSAffineTransform()
            transform.translateX(by: rect.width, yBy: 0)
            transform.scaleX(by: -1, yBy: 1)
            transform.concat()
            frame.draw(in: rect)
            return true
        }
    }
    }
    var gaitTime = 0.0
    var runsToTarget = false
    var restTicks = 0
    let workoutScene = 7
    var workoutAlertTick: Int?
    var lastCompletedScene = -1
    var restScene = -1
    var holdTicks = 265
    let sceneNames = ["Şezlongda kitap oku", "Koltukta TV izle", "Reels izle", "Taburede düşün", "Yatakta uyu", "Yemek ye", "Saçını kurut", "Pilates ve yoga yap"]
    let sceneMenu = NSMenu(title:"Bekleme sahnesi")
    var passageTarget: Int?
    var canChooseScene: Bool {
        !screenOnly && mode == .fixed && !expanded && !unread && destination == nil && pickers.isEmpty && passageFrame == nil
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === moodMenu {
            for item in menu.items where !item.isSeparatorItem {
                item.isEnabled = canChooseScene
                item.state = item.tag == (selectedMood ?? -1) ? .on : .off
            }
            return
        }
        if menu === classicMenu {
            for item in menu.items { item.isEnabled = canChooseScene }
            return
        }
        guard menu === sceneMenu else { return }
        for item in menu.items where !item.isSeparatorItem {
            item.state = item.tag >= 0 && item.tag == restScene ? .on : .off
            item.isEnabled = canChooseScene && (item.tag < 0 || item.tag != restScene)
        }
    }
    @objc func chooseScene(_ item: NSMenuItem) {
        guard canChooseScene else { return }
        let target = item.tag == -1 ? (lastCompletedScene+1)%sceneNames.count : item.tag
        guard sceneNames.indices.contains(target), target != restScene else { return }
        selectedMood = nil
        manualRest = true
        beginPassage(to:target)
    }
    var disabledRest=Set<Int>()
    func nextAutomaticScene() -> Int? {
        for offset in 1...sceneNames.count {
            let next=(lastCompletedScene+offset)%sceneNames.count
            if !disabledRest.contains(next) {return next}
        }
        return nil
    }
    @objc func toggleAutomaticScene(_ sender:NSMenuItem) {
        let id=sender.tag
        if disabledRest.contains(id) {disabledRest.remove(id)} else {disabledRest.insert(id)}
        sender.state=disabledRest.contains(id) ? .off : .on
        if !testMode {UserDefaults.standard.set(Array(disabledRest).sorted(),forKey:"excludedAutomaticScenes")}
        if !manualRest && disabledRest.contains(id) && (restScene==id || passageTarget==id) {resetLeisure()}
    }
    var manualRest = false
    func beginPassage(to target: Int) {
        guard let point = anchor else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(point) }?.frame ?? area
        let left = screen.minX-avatarSize.width/2-point.x
        let right = screen.maxX+avatarSize.width/2-point.x
        edgeDistance = abs(left) < right ? left : right
        outgoingImage = badge.image
        passageTarget = target
        passageFrame = 0
    }
    var passageFrame: Int?
    var edgeDistance: CGFloat = 0
    var outgoingImage: NSImage?
    func resetLeisure() {
        manualRest = false
        let interrupted = passageFrame != nil
        classicSelection = nil
        restTicks = 0
        restScene = -1
        workoutAlertTick = nil
        holdTicks = 265
        passageFrame = nil
        passageTarget = nil
        outgoingImage = nil
        panel.alphaValue = 1
        if interrupted { layout(expand:expanded) }
    }
    func advancePassage() {
        guard let f = passageFrame, let next = passageTarget, let point = anchor else { return }
        let fadeOnly = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func ease(_ value: CGFloat) -> CGFloat { value*value*(3-2*value) }
        var offset: CGFloat = 0
        if f < 15 {
            badge.image = outgoingImage
            panel.alphaValue = 1-CGFloat(f)/15
        } else if f < 54 {
            badge.image = classicFrame(3,elapsed:Double(f-15)/39*classicBeats[3].reduce(0,+))
            panel.alphaValue = min(1,CGFloat(f-15)/12)
        } else if f < 105 {
            let u = ease(CGFloat(f-54)/50)
            offset = edgeDistance*u
            let cycle = edgeDistance < 0 ? walkingLeft : walking
            badge.image = cycle[(f-54)%cycle.count]
            panel.alphaValue = 1-max(0,(u-0.85)/0.15)
        } else if f < 151 {
            let u = ease(CGFloat(f-105)/45)
            offset = edgeDistance*(1-u)
            badge.image = next == workoutScene ? workoutFrame(at:0) : resting[next][0]
            panel.alphaValue = min(1,u*2)
        } else {
            lastCompletedScene = next
            if !testMode { UserDefaults.standard.set(next+1,forKey:"daySceneIndex") }
            restScene = next
            sportStart = ProcessInfo.processInfo.systemUptime
            restTicks = 0
            holdTicks = Int.random(in:1060...1765)
            passageFrame = nil
            passageTarget = nil
            outgoingImage = nil
            panel.alphaValue = 1
            layout(expand:false)
            return
        }
        panel.setFrameOrigin(NSPoint(x:point.x-avatarSize.width/2+(fadeOnly ? 0 : offset),y:point.y-avatarSize.height/2))
        passageFrame = f+1
    }
    func dissolvePose(_ from:NSImage, _ to:NSImage, progress:CGFloat) -> NSImage {
        if progress <= 0 { return from }
        if progress >= 1 { return to }
        // Match the button's proportional scaling throughout the dissolve, including both endpoints.
        let canvas = NSSize(width:320,height:464)
        return NSImage(size:canvas,flipped:false) { bounds in
            func fit(_ image:NSImage) -> NSRect {
                let scale = min(bounds.width/image.size.width,bounds.height/image.size.height)
                let size = NSSize(width:image.size.width*scale,height:image.size.height*scale)
                return NSRect(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2,width:size.width,height:size.height)
            }
            from.draw(in:fit(from),from:.zero,operation:.sourceOver,fraction:1-progress)
            to.draw(in:fit(to),from:.zero,operation:.plusLighter,fraction:progress)
            return true
        }
    }
    let classicNames = ["Ayakta bekle", "Dön ve öpücük gönder", "Çark ve şpagat", "Selam ver", "Takla ve iniş", "Düşün", "Omuz silk", "Bilgisayarda yaz", "Çömel", "Sağa bak", "Yukarı bak"]
    let classicMenu = NSMenu(title:"Klasik hareketler")
    lazy var classics: [[NSImage]] = classicNames.indices.map { $0 == 0 ? self.frames : self.poses("Classic/\($0)",count:self.classicBeats[$0].count) }
    lazy var exercises: [[NSImage]] = (0..<8).map { poses("Exercise/\($0)",count:12) }
    var sportStart = ProcessInfo.processInfo.systemUptime
    var classicStart = ProcessInfo.processInfo.systemUptime
    var classicSelection: Int?
    // Durations in seconds. Anticipation, contact, recovery and held gestures have separate beats.
    let classicBeats: [[Double]] = [
        [0.42,0.28,0.25,0.38,0.28,0.35],
        [0.22,0.12,0.10,0.12,0.18,0.15,0.27,0.34],
        [0.30,0.15,0.11,0.09,0.11,0.13,0.20,0.60],
        [0.32,0.17,0.29,0.36],
        [0.24,0.14,0.12,0.15,0.46],
        [0.28,0.16,0.17,0.28,0.34,0.24,0.18,0.29],
        [0.25,0.16,0.19,0.18,0.33,0.30],
        [0.20,0.11,0.10,0.13,0.09,0.15,0.12,0.09,0.13,0.10,0.18,0.24],
        [0.27,0.15,0.20,0.26,0.35,0.47],
        [0.31,0.17,0.16,0.16,0.17,0.19,0.23,0.31],
        [0.31,0.19,0.17,0.16,0.16,0.18,0.22,0.32]
    ]
    // Only adjacent drawings with almost identical silhouettes get a short optical dissolve.
    let subtleTransitions: [Int:Set<Int>] = [0:[0,1,2,3,5],6:[0,2],9:[0,1,6],10:[0,4,5,6]]
    func classicFrame(_ id:Int, elapsed:Double) -> NSImage {
        let beats = classicBeats[id]
        var phase = max(0,elapsed).truncatingRemainder(dividingBy:beats.reduce(0,+))
        for (i, duration) in beats.enumerated() {
            if phase < duration {
                let transition = min(0.09,duration*0.4)
                if subtleTransitions[id]?.contains(i) == true && phase > duration-transition {
                    return dissolvePose(classics[id][i],classics[id][(i+1)%beats.count],
                                        progress:CGFloat((phase-duration+transition)/transition))
                }
                return classics[id][i]
            }
            phase -= duration
        }
        return classics[id].last!
    }
    @objc func playClassic(_ item:NSMenuItem) {
        guard classicNames.indices.contains(item.tag), canChooseScene else { return }
        resetLeisure()
        selectedMood = nil
        classicSelection = item.tag
        classicStart = ProcessInfo.processInfo.systemUptime
        badge.image = classics[item.tag][0]
    }
    // Last drawing where the same leg still leads, in stage order.
    let workoutPeak = [11,9,7,11,11,11,11,10]
    func workoutFrame(at seconds:Double) -> NSImage {
        // Each stage plays four complete repetitions, then dissolves into the next starting drawing.
        let stageSeconds = 12.0
        let stage = Int(seconds/stageSeconds)%exercises.count
        let t = seconds.truncatingRemainder(dividingBy:stageSeconds)
        if t >= 11.2 {
            return dissolvePose(exercises[stage][0],exercises[(stage+1)%exercises.count][0],
                                progress:CGFloat((t-11.2)/0.8))
        }
        let phase = t.truncatingRemainder(dividingBy:2.8)
        let peak = workoutPeak[stage]
        let steps = Double(peak-1)
        let frame:Int
        if phase < 0.38 { frame = 0 }
        else if phase < 1.38 { frame = min(peak-1,1+Int((phase-0.38)*steps)) }
        else if phase < 1.80 { frame = peak }
        else { frame = max(1,peak-1-Int((phase-1.80)*steps)) }
        return exercises[stage][frame]
    }
    let moodNames = ["Mutlu","Üzgün","Şaşkın","Sinirli","Heyecanlı","Meraklı","Düşünceli","Şok olmuş","Utanmış","Gururlu","Rahatlamış","Muzip","Flörtöz"]
    let moodMenu = NSMenu(title:"Duygular")
    lazy var moodPoses = poses("Emotions",count:16)
    lazy var moodMotion = (0..<15).map { poses("MoodMotion/\($0)",count:7) }
    var selectedMood: Int?
    var moodStart = 0.0

    @objc func chooseMood(_ item:NSMenuItem) {
        guard canChooseScene, item.tag == -1 || moodNames.indices.contains(item.tag) else { return }
        resetLeisure()
        selectedMood = item.tag == -1 ? nil : item.tag
        moodStart = ProcessInfo.processInfo.systemUptime
        renderDrawnMotion(now:moodStart)
    }

    func moodFrame(_ id:Int, elapsed:Double) -> NSImage {
        let settled = moodPoses[id]
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return settled }
        // Shyness and flirtation both avert the eyes, then settle into distinct final expressions.
        let first = id == 8 ? moodPoses[14] : (id == 12 ? moodPoses[13] : settled)
        func transition(_ source:NSImage, _ strip:Int, _ target:NSImage, _ position:Double) -> NSImage {
            let frames = moodMotion[strip]
            let index = Int(max(0,position)*Double(frames.count+1))
            if index == 0 { return source }
            if index > frames.count { return target }
            return frames[index-1]
        }
        let entrance = id == 7 ? 0.36 : 0.54
        if elapsed < entrance { return transition(moodPoses[15],id,first,elapsed/entrance) }
        if first !== settled && elapsed < 1.42 {
            return transition(first,id == 8 ? 14 : 13,settled,(elapsed-0.88)/0.54)
        }
        return settled
    }

    func renderDrawnMotion(now:Double) {
        guard !unread, destination == nil, passageFrame == nil, mode != .hidden, pickers.isEmpty else { return }
        if renderCompanion(now:now) { return }
        if let mood = selectedMood, canChooseScene {
            badge.image = moodFrame(mood,elapsed:now-moodStart)
            return
        }
        if let selection = classicSelection {
            let elapsed = now-classicStart
            if elapsed < classicBeats[selection].reduce(0,+) {
                badge.image = classicFrame(selection,elapsed:elapsed)
                return
            }
            classicSelection = nil
        }
        if restScene == workoutScene { badge.image = workoutFrame(at:max(0,now-sportStart)) }
        else if restScene < 0 { badge.image = classicFrame(0,elapsed:now) }
    }

    func renderCompanion(now:Double) -> Bool {
        guard screenOnly else {return false}
        if mode == .hidden {return true}
        defer { if drawSample != nil {drawImage=badge.image} }
        let elapsed=now-reactionStart
        if unread && !expanded { badge.image=phone[index]; return true }
        if let mood=reactionMood,!disabledReactions.contains(mood) {
            badge.image=moodFrame(mood,elapsed:elapsed)
        } else if reactionWork && !disabledReactions.contains(-1) {
            badge.image=classicFrame(7,elapsed:elapsed)
        } else {badge.image=moodPoses[15]}
        return true
    }
    func updateLeisure() {
        if renderCompanion(now:ProcessInfo.processInfo.systemUptime) { return }
        if selectedMood != nil && canChooseScene {
            renderDrawnMotion(now:ProcessInfo.processInfo.systemUptime)
            return
        }
        if restScene == workoutScene && unread && !expanded && destination == nil && passageFrame == nil {
            let t = (workoutAlertTick ?? -1) + 1
            workoutAlertTick = t
            if t < 7 {
                badge.image = dissolvePose(workoutFrame(at:max(0,ProcessInfo.processInfo.systemUptime-sportStart)),resting[workoutScene][8],progress:min(1,CGFloat(t+1)/4))
                return
            }
        }
        if classicSelection != nil {
            if canChooseScene { renderDrawnMotion(now:ProcessInfo.processInfo.systemUptime); return }
            classicSelection = nil
        }
        let eligible = !expanded && !unread && destination == nil && pickers.isEmpty && (mode == .fixed || mode == .roam)
        if eligible {
            if passageFrame != nil { return }
            restTicks += 1
            if restTicks >= holdTicks {
                manualRest = false
                if let next=nextAutomaticScene(),next != restScene {beginPassage(to:next);return}
                restTicks=0
            }
        } else if restTicks != 0 || passageFrame != nil || restScene >= 0 { resetLeisure() }
        guard destination == nil || expanded || unread && mode == .roam else { return }
        if unread { badge.image = phone[index] }
        else if eligible && restScene >= 0 {
            let cycle = resting[restScene]
            badge.image = restScene == workoutScene ? workoutFrame(at:max(0,ProcessInfo.processInfo.systemUptime-sportStart)) : cycle[(cycle.count == 6 ? restTicks/4 : restTicks) % cycle.count]
        } else { badge.image = classicFrame(0,elapsed:ProcessInfo.processInfo.systemUptime) }
    }
    lazy var resting = sceneNames.indices.map { poses("Rest"+String($0),count:$0 == workoutScene ? 9 : ($0 == 0 ? 36 : 6)) }
    var gaitTimer: Timer?
    var revealSentID: String?
    func poses(_ folder: String, count: Int = 6) -> [NSImage] {
        (0..<count).compactMap { NSImage(contentsOf: Bundle.main.resourceURL!
            .appendingPathComponent(folder + "/" + String($0) + ".png")) }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter, didReceive response:UNNotificationResponse, withCompletionHandler completionHandler:@escaping ()->Void) {
        DispatchQueue.main.async { self.show(); completionHandler() }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter, willPresent notification:UNNotification, withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void) {
        completionHandler([.banner,.sound])
    }
    func updatePresence() {
        let now=Date().timeIntervalSince1970
        let typing = paired && rows.contains { row in
            row.answer == nil && (row.status == "queued" || row.status == "waiting") && (row.typing_until ?? 0) > now
        }
        if typingLine.isHidden == typing {
            typingLine.isHidden = !typing
            if expanded { layout(expand:true) }
        }
        demo.textColor = (typing || paired && tunnelOnline) ? NSColor(srgbRed:0,green:0.43,blue:0.34,alpha:1) : .secondaryLabelColor
        if typing { demo.stringValue = "Yazıyor…" }
        else if paired && tunnelOnline { demo.stringValue = "● Çevrimiçi" }
        else {
            let last=rows.compactMap { $0.answered_at }.max()
            let when=last.map { DateFormatter.localizedString(from:Date(timeIntervalSince1970:$0),dateStyle:.short,timeStyle:.short) }
            demo.stringValue = when.map { "Çevrimdışı · Son yanıt " + $0 } ?? (paired ? "Çevrimdışı" : "Eşleşme bekleniyor")
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.contentView = root
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .aqua)
        root.addSubview(bubble)
        root.addSubview(badge)
        badge.movableAnchor = { [weak self] in
            guard let self, self.mode == .fixed, self.destination == nil, self.passageFrame == nil else { return nil }
            return self.anchor
        }
        badge.place = { [weak self] point, cursor in
            guard let self else { return }
            self.destinationScreen = NSScreen.screens.first { $0.frame.contains(cursor) }
            self.anchor = self.confined(point)
            self.destinationScreen = nil
            self.layout(expand: self.expanded)
        }
        badge.title = ""
        badge.isBordered = false
        if let cell = badge.cell as? NSButtonCell {
            cell.highlightsBy = []
            cell.showsStateBy = []
        }
        badge.imagePosition = .imageOnly
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.image = frames[0]
        badge.target = self
        badge.action = #selector(toggle)
        badge.toolTip = "Natasha • Aç / küçült"
        badge.setAccessibilityLabel("Natasha konuşma balonu")
        if !testMode {
            lastCompletedScene = min(sceneNames.count,max(0,UserDefaults.standard.integer(forKey:"daySceneIndex")))-1
            let stored = UserDefaults.standard.double(forKey:"avatarScale")
            if scaleChoices.contains(stored) { avatarScale = stored }
        }
        let menu = NSMenu()
        let settings = menu.addItem(withTitle:"Ayarlar",action:nil,keyEquivalent:"")
        let settingsMenu = NSMenu(title:"Ayarlar")
        settings.submenu = settingsMenu
        settingsMenu.addItem(withTitle:retentionMenu.title,action:nil,keyEquivalent:"").submenu=retentionMenu
        for (days,title) in [(0,"Süresiz"),(30,"30 gün"),(90,"90 gün"),(365,"1 yıl")] {
            let item=retentionMenu.addItem(withTitle:title,action:#selector(chooseRetention(_:)),keyEquivalent:"");item.tag=days;item.target=self
        }
        transcript.earlier = { [weak self] in self?.fetchEarlier() }
        NotificationCenter.default.addObserver(forName:NSScrollView.didLiveScrollNotification,object:transcript,queue:.main) { [weak self] _ in
            if let self, self.transcript.contentView.bounds.minY<90 { self.fetchEarlier() }
        }
        transcript.saveFile = { [weak self] in self?.saveAttachment($0,$1) }
        screenItem.title = "Ekrana eşlik et…"; screenItem.target = self
        screenItem.action = #selector(toggleCompanion); settingsMenu.addItem(screenItem)
        if !testMode { screenCompanion.setInterval(UserDefaults.standard.integer(forKey:"screenIntervalSeconds")) }
        settingsMenu.addItem(withTitle:intervalMenu.title,action:nil,keyEquivalent:"").submenu = intervalMenu
        for seconds in ScreenCompanion.intervals {
            let label = seconds < 60 ? "\(seconds) saniye" : "\(seconds/60) dakika"
            let option = intervalMenu.addItem(withTitle:label,action:#selector(chooseScreenInterval(_:)),keyEquivalent:"")
            option.target = self; option.tag = seconds
            option.state = seconds == screenCompanion.interval ? .on : .off
        }
        let idleMenu=NSMenu(title:"Otomatik bekleme sahneleri")
        settingsMenu.addItem(withTitle:idleMenu.title,action:nil,keyEquivalent:"").submenu=idleMenu
        if !testMode {disabledRest=Set(UserDefaults.standard.array(forKey:"excludedAutomaticScenes") as? [Int] ?? [])}
        for (id,title) in sceneNames.enumerated() {
            let item=idleMenu.addItem(withTitle:title,action:#selector(toggleAutomaticScene(_:)),keyEquivalent:"")
            item.target=self;item.tag=id;item.state=disabledRest.contains(id) ? .off : .on
        }
        let animationMenu=NSMenu(title:"Eşlik animasyonları")
        settingsMenu.addItem(withTitle:animationMenu.title,action:nil,keyEquivalent:"").submenu=animationMenu
        if !testMode { disabledReactions=Set(UserDefaults.standard.array(forKey:"excludedScreenReactions") as? [Int] ?? []) }
        for id in [0,1,2,5,6,8,-1] {
            let item=animationMenu.addItem(withTitle:id == -1 ? "Bilgisayarda çalışma" : moodNames[id],action:#selector(toggleReaction(_:)),keyEquivalent:"")
            item.target=self;item.tag=id;item.state=disabledReactions.contains(id) ? .off : .on
        }
        screenCompanion.sharing = { [weak self] active in self?.setScreenOnly(active) }
        screenCompanion.sceneChanged = { [weak self] in self?.clearReaction("Ekran değişti; seçili tepki bırakıldı") }
        settingsMenu.addItem(screenResult)
        settingsMenu.addItem(withTitle:"Eşlik zaman çizelgesi…",action:#selector(showTiming),keyEquivalent:"").target=self
        screenCompanion.trace.onChange = { [weak self] in self?.refreshTimingSoon() }
        badge.afterFrame = { [weak self] image in
            guard let self,let id=self.drawSample,let expected=self.drawImage,expected === image else{return}
            self.screenCompanion.trace.mark(id,"AppKit ilk tepki karesini çizdi")
            self.drawSample=nil;self.drawImage=nil
        }
        screenCompanion.changed = { [weak self] in self?.screenItem.title = $0 }
        screenCompanion.localResult = { [weak self] score,timing in self?.applyReaction(score,timing:timing) }
        screenCompanion.refresh = { [weak self] id,jpeg in
            do {try self?.bridge.screen(["action":"screen_refresh","id":id,"jpeg":jpeg])}
            catch {self?.stopCompanion()}
        }
        screenCompanion.output = { [weak self] id,jpeg in
            self?.screenCompanion.trace.mark(id,"IPC gönderimi başladı")
            do { try self?.bridge.screen(["action":"screen_frame","id":id,"jpeg":jpeg])
                self?.screenCompanion.trace.mark(id,"IPC yazımı tamamlandı")
            }
            catch { self?.stopCompanion() }
        }
        screenCompanion.revoked = { [weak self] in try? self?.bridge.screen(["action":"screen_off"]) }
        if !testMode {
            for name in [NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.screensDidSleepNotification] {
                NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(stopScreenSharing(_:)),name:name,object:nil)
            }
            DistributedNotificationCenter.default().addObserver(self,selector:#selector(stopScreenSharing(_:)),name:NSNotification.Name("com.apple.screenIsLocked"),object:nil)
        }
        settingsMenu.addItem(withTitle:"Avatar boyu",action:nil,keyEquivalent:"").submenu = sizeMenu
        for (n,scale) in scaleChoices.enumerated() {
            let item = sizeMenu.addItem(withTitle:"%"+String(Int(scale*100)),action:#selector(chooseSize(_:)),keyEquivalent:"")
            item.target = self
            item.tag = n
            item.state = avatarScale == scale ? .on : .off
        }
        menu.addItem(withTitle: "Çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        if !testMode {
            mode = UserDefaults.standard.string(forKey: "motionMode").flatMap(MotionMode.init(rawValue:)) ?? (UserDefaults.standard.bool(forKey:"roam") ? .roam : .fixed)
        }
        for choice in MotionMode.allCases {
            let item = menu.addItem(withTitle: choice.rawValue, action: #selector(chooseMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == mode ? .on : .off
        }
        moodMenu.autoenablesItems = false
        moodMenu.delegate = self
        for tag in -1..<moodNames.count {
            let title = tag < 0 ? "Doğal bekleyiş" : moodNames[tag]
            let item = moodMenu.addItem(withTitle:title,action:#selector(chooseMood(_:)),keyEquivalent:"")
            item.tag = tag
            item.target = self
            if tag == -1 {
                let divider = NSMenuItem.separator()
                divider.tag = -2
                moodMenu.addItem(divider)
            }
        }
        menu.addItem(withTitle:moodMenu.title,action:nil,keyEquivalent:"").submenu = moodMenu
        classicMenu.autoenablesItems = false
        classicMenu.delegate = self
        for (id,title) in classicNames.enumerated() {
            let item = classicMenu.addItem(withTitle:title,action:#selector(playClassic(_:)),keyEquivalent:"")
            item.target = self
            item.tag = id
        }
        menu.addItem(withTitle:classicMenu.title,action:nil,keyEquivalent:"").submenu = classicMenu
        sceneMenu.autoenablesItems = false
        sceneMenu.delegate = self
        let nextScene = sceneMenu.addItem(withTitle:"Sıradaki sahne",action:#selector(chooseScene(_:)),keyEquivalent:"")
        nextScene.target = self
        nextScene.tag = -1
        let sceneSeparator = NSMenuItem.separator()
        sceneSeparator.tag = -2
        sceneMenu.addItem(sceneSeparator)
        for (i,title) in sceneNames.enumerated() {
            let item = sceneMenu.addItem(withTitle:title,action:#selector(chooseScene(_:)),keyEquivalent:"")
            item.tag = i
            item.target = self
        }
        menu.addItem(withTitle:sceneMenu.title,action:nil,keyEquivalent:"").submenu = sceneMenu
        menu.addItem(withTitle: "Bir yere gönder…", action: #selector(pickLocation), keyEquivalent: "").target = self
        let pairing=NSMenuItem(title:"Sohbet bağlantısı…",action:#selector(pairHelp),keyEquivalent:"")
        pairing.target=self
        menu.insertItem(pairing,at:0)
        badge.menu = menu
        options.image = NSImage(systemSymbolName:"ellipsis.circle",accessibilityDescription:"Sohbet seçenekleri")
        options.isBordered=false
        options.target=self; options.action = #selector(optionsMenu)
        options.contentTintColor=accent
        portrait.image=NSImage(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("Portrait.png"))
        portrait.imageScaling = .scaleProportionallyUpOrDown
        portrait.wantsLayer=true
        portrait.layer?.cornerRadius=18
        portrait.layer?.masksToBounds=true
        divider.boxType = .separator
        for v in [portrait as NSView,options,divider] { bubble.addSubview(v) }
        bubble.addSubview(transcript)
        typingLine.setAccessibilityLabel("Natasha yazıyor")
        typingLine.isHidden = true
        bubble.addSubview(footerDock)
        footerDock.addSubview(typingLine)
        attachmentList.documentView=attachmentRows;attachmentList.hasVerticalScroller=true;attachmentList.autohidesScrollers=true;attachmentList.drawsBackground=false
        footerDock.addSubview(attachmentList)
        for view in [name, demo, userLine, reply] as [NSView] { bubble.addSubview(view) }
        footerDock.addSubview(composer)
        composer.wantsLayer = true
        composer.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.8).cgColor
        composer.layer?.cornerRadius = 20
        composer.layer?.borderWidth = 1
        composer.layer?.borderColor = NSColor.black.withAlphaComponent(0.13).cgColor
        composer.addSubview(draftScroll)
        draftScroll.drawsBackground = false
        draftScroll.hasVerticalScroller = true
        draftScroll.autohidesScrollers = true
        draftScroll.documentView = input
        input.allowsUndo = true
        input.isRichText = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        attach.isBordered=false;attach.target=self;attach.action = #selector(attachFile);attach.image=NSImage(systemSymbolName:"paperclip",accessibilityDescription:"Dosya ekle");attach.toolTip="Dosya ekle"
        composer.addSubview(attach)
        composer.addSubview(send)
        input.drawsBackground = false
        input.focusRingType = .none
        input.font = .systemFont(ofSize: 14)
        input.textColor = ink
        input.insertionPointColor = accent
        input.setAccessibilityLabel("Natasha’ya mesaj")
        input.resizeAction = { [weak self] in if self?.expanded == true { self?.layout(expand:true) } }
        input.submitAction = { [weak self] in self?.submit() }
        send.title = "↑"
        send.isBordered = false
        send.font = .systemFont(ofSize: 18, weight: .semibold)
        send.contentTintColor = .white
        send.wantsLayer = true
        send.layer?.backgroundColor = accent.cgColor
        send.layer?.cornerRadius = 13
        send.target = self
        send.action = #selector(submit)
        send.toolTip = "Gönder"
        send.setAccessibilityLabel("Gönder")
        userLine.lineBreakMode = .byTruncatingTail
        reply.maximumNumberOfLines = 2
        reply.cell?.wraps = true
        reply.lineBreakMode = .byWordWrapping
        layout(expand: false)
        timer = Timer.scheduledTimer(withTimeInterval: 0.17, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.index = (self.index + 1) % self.phone.count
            self.ticks += 1
            if !self.typingLine.isHidden { self.typingLine.phase = self.ticks; self.typingLine.needsDisplay = true }
            self.updateLeisure()
            if self.ticks % 6 == 0 { self.updatePresence() }
            self.stepMotion()
        }
        if !testMode {
            gaitTimer = Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true) { [weak self] _ in
                guard let self else { return }
                if self.passageFrame != nil { self.advancePassage(); return }
                self.renderDrawnMotion(now:ProcessInfo.processInfo.systemUptime)
                if let target=self.destination, let point=self.anchor, target.x == point.x,
                   target.y < (self.verticalStart ?? point.y)-90 {
                    self.stepMotion(smoothDrop:true)
                    return
                }
                guard self.destination?.x != self.anchor?.x, self.destination != nil else { return }
                self.stepMotion(horizontalOnly:true)
            }
        }
        if let timer {RunLoop.main.add(timer,forMode:.common)}
        if let gaitTimer {RunLoop.main.add(gaitTimer,forMode:.common)}
        if testMode {
            if CommandLine.arguments.contains("--test-transport") {
                precondition(ProcessInfo.processInfo.environment["NATASHA_STATE_DIR"] != nil)
                let id = UUID().uuidString.lowercased()
                bridge.receive = { [weak self] update in
                    guard let self = self else { return }
                    if update.paired == false {
                        try! self.bridge.send("Yerel taşıma testi", id: id)
                    }
                    if update.rejected == id {
                        self.bridge.finish()
                        print("PASS · native app → bundled helper → native app, offline draft rejected")
                        exit(0)
                    }
                }
                bridge.stopped = { exit(3) }
                try! bridge.start()
                DispatchQueue.main.asyncAfter(deadline: .now()+12) { exit(4) }
                return
            }
            runChecks()
            return
        }
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { _,_ in }
        bridge.receive = { [weak self] update in self?.apply(update) }
        bridge.stopped = { [weak self] in self?.disconnected() }
        do { try bridge.start() } catch { disconnected() }
        if mode != .hidden { panel.orderFrontRegardless() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.panel.isKeyWindow else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.collapse()
                return nil
            }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "q" {
                NSApp.terminate(nil)
                return nil
            }
            return event
        }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context = context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Companion>.fromOpaque(context).takeUnretainedValue().show()
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let id = EventHotKeyID(signature: 0x42414C4E, id: 1)
        if installed != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey), id,
            GetApplicationEventTarget(), 0, &hotkey) != noErr {
            badge.toolTip = "Kısayol kullanımda • Natasha’ya tıklayın"
        }
    }

    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool {
        show()
        return true
    }
    func layout(expand: Bool) {
        let bounds = area
        let aw = avatarSize.width, ah = avatarSize.height
        let rawPoint = anchor ?? NSPoint(x: bounds.maxX-aw/2, y: bounds.midY)
        let point = destinationScreen != nil && destination != nil && !expand ? rawPoint : confined(rawPoint)
        if destinationScreen == nil { anchor = point }
        let left = point.x-aw/2-bounds.minX, right = bounds.maxX-point.x-aw/2
        let opensRight = right > left
        let width = expand ? min(412+aw, aw+max(left, right)) : aw
        var height = expand ? min(486,bounds.height) : ah
        let x = opensRight ? point.x-aw/2 : point.x+aw/2-width
        var y = min(max(bounds.minY, point.y-height/2), bounds.maxY-height)
        if destinationScreen != nil && destination != nil && !expand { y = point.y-ah/2 }
        var badgeY = point.y-ah/2-y
        if !screenOnly && mode == .peek && !expand {
            // Clip the lower body at the visible desktop edge, including on stacked displays.
            let phase = ticks % 34
            let progress = min(1, max(0, min(CGFloat(phase)/5, CGFloat(26-phase)/5)))
            height = unread ? ah*0.74 : 2+ah*0.32*progress
            y = bounds.minY-8
            badgeY = height-ah
        }
        panel.setFrame(NSRect(x:x, y:y, width:width, height:height), display:true)
        badge.frame = NSRect(x: opensRight ? 0 : width-aw, y: badgeY, width:aw, height:ah)
        badge.imageScaling = .scaleProportionallyUpOrDown
        bubble.isHidden = !expand
        expanded = expand
        if expand {
            bubble.frame = NSRect(x: opensRight ? aw : 2, y: 8, width: width-aw-2, height: height-16)
            bubble.tailOnLeft = opensRight
            bubble.tailY = max(18, min(bubble.bounds.height-36, badge.frame.midY-8))
            bubble.needsDisplay = true
            let inner = bubble.bounds.width-48
            portrait.frame = NSRect(x:16,y:bubble.bounds.height-52,width:36,height:36)
            options.frame=NSRect(x:bubble.bounds.width-56,y:bubble.bounds.height-47,width:28,height:28)
            divider.frame=NSRect(x:14,y:bubble.bounds.height-66,width:inner+8,height:1)
            name.font = .systemFont(ofSize:16,weight:.semibold); name.textColor=ink
            name.frame = NSRect(x:60,y:bubble.bounds.height-35,width:150,height:21)
            demo.frame = NSRect(x: 60, y: bubble.bounds.height-52, width: inner-78, height: 16)
            demo.alignment = .left
            userLine.frame = NSRect(x: 18, y: 98, width: inner, height: 16)
            reply.frame = NSRect(x: 18, y: userLine.stringValue.isEmpty ? 57 : 50, width: inner, height: 46)
            transcript.isHidden = false
            let measured = (input.string as NSString).boundingRect(with:NSSize(width:max(40,inner-80),height:1000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:14)]).height
            let composeHeight = min(86,max(40,ceil(measured)+20))
            let listHeight=CGFloat(min(3,draftFiles.count))*24
            let footerHeight=composeHeight+18+listHeight
            bubble.footerHeight = footerHeight
            footerDock.frame=NSRect(x:0,y:0,width:bubble.bounds.width,height:footerHeight+(typingLine.isHidden ? 0 : 30))
            attachmentList.isHidden=draftFiles.isEmpty
            attachmentList.frame=NSRect(x:20,y:composeHeight+12,width:inner,height:listHeight)
            let listWidth=max(20,inner-16)
            attachmentRows.frame=NSRect(x:0,y:0,width:listWidth,height:CGFloat(draftFiles.count)*24)
            for (i,view) in attachmentRows.subviews.enumerated() {
                let y=CGFloat(i/2)*24
                view.frame = i.isMultiple(of:2) ? NSRect(x:4,y:y+4,width:listWidth-34,height:18) : NSRect(x:listWidth-26,y:y,width:24,height:24)
            }
            let bottom = footerDock.frame.maxY+2
            typingLine.frame = NSRect(x:18,y:footerHeight+2,width:54,height:26)
            transcript.frame = NSRect(x:12,y:bottom,width:inner+8,height:max(40,bubble.bounds.height-bottom-70))
            userLine.isHidden = true
            reply.isHidden = !rows.isEmpty
            if rows.isEmpty { reply.frame.origin.y = bubble.bounds.midY }
            composer.frame = NSRect(x: 15, y: 10, width: inner+6, height: composeHeight)
            attach.frame=NSRect(x:3,y:6,width:26,height:26)
            draftScroll.frame = NSRect(x:30,y:7,width:composer.bounds.width-70,height:composeHeight-14)
            input.minSize = NSSize(width:0,height:draftScroll.contentSize.height)
            input.setFrameSize(NSSize(width:draftScroll.contentSize.width,height:max(input.frame.height,draftScroll.contentSize.height)))
            send.frame = NSRect(x: composer.bounds.width-32, y: 5, width: 26, height: 26)
        }
        updateCable(expand:expand)
        if panel.hasShadow != expand { panel.hasShadow = expand }
        panel.invalidateShadow()
    }

    @objc func toggle() { if expanded { collapse() } else { show() } }

    @objc func show() {
        endPicking()
        resetLeisure()
        if mode == .hidden { setMode(.fixed) }
        unread = false
        layout(expand: true)
        transcript.display(rows,revealLatest:true)
        if !testMode {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        panel.makeFirstResponder(input)
    }

    func collapse() {
        if browsed || pageRequest != nil { rows=latest;hasEarlier=latestHasEarlier;browsed=false;pageRequest=nil;transcript.display(rows,revealLatest:true) }
        panel.makeFirstResponder(nil)
        layout(expand: false)
        if !testMode { panel.resignKey(); if mode != .hidden { panel.orderFrontRegardless() } }
    }

    @objc func submit() {
        let text = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !draftFiles.isEmpty), sendingID == nil else { return }
        guard paired else {
            reply.stringValue = "Bağlantı kurulunca gönderebilirsin."
            return
        }
        let id = UUID().uuidString.lowercased()
        sendingID = id
        revealSentID = id
        submittedText = text
        do {
            if !draftFiles.isEmpty { try bridge.sendFiles(draftFiles.map { ["mime":$0.mime,"data":$0.data.base64EncodedString()] },text:text,id:id) }
            else { try bridge.send(text,id:id) }
        } catch { disconnected() }
    }

    func apply(_ update: BridgeUpdate) {
        if let id=update.exportID,let url=exports.removeValue(forKey:id) {
            guard let encoded=update.fileData,let data=Data(base64Encoded:encoded),!data.isEmpty else {problem("Ek bulunamadı.");return}
            do {try data.write(to:url,options:.atomic)} catch {problem("Ek kaydedilemedi.")};return
        }
        if let n=update.preview,let days=update.days {
            let alert=NSAlert();alert.messageText=days==0 ? "Geçmiş süresiz saklansın mı?" : "Geçmiş " + String(days) + " gün saklansın mı?"
            alert.informativeText=String(n)+" eski konuşma kaydı ve bunlara ait ekler temizlenecek. Bekleyen mesajlar korunur."
            alert.addButton(withTitle:"Uygula");alert.addButton(withTitle:"Vazgeç")
            if alert.runModal() == .alertFirstButtonReturn {try? bridge.screen(["action":"setRetention","days":String(days)])};return
        }
        if update.resetHistory==true { browsed=false;pageRequest=nil;rows=latest;hasEarlier=latestHasEarlier;transcript.display(rows,revealLatest:true);return }
        if let part=update.page {
            guard expanded, pageRequest != nil, pageRequest==update.request else{return}
            pageRequest=nil;browsed=true;hasEarlier=update.hasMore ?? false
            rows=mergeHistory(part,rows);transcript.display(rows,preserveAnchor:true);return
        }
        if let point=update.screenTrace {
            screenCompanion.trace.mark(point.id,point.event,at:point.time);return
        }
        if let score = update.sampleScore { react(score); return }
        if let id = update.sampleProgress, screenCompanion.pending == id {
            if update.sampleStage=="refreshed" {screenCompanion.refreshed(id);return}
            if update.sampleStage=="read" {screenCompanion.markRead(id)}
            screenItem.title = update.sampleStage == "read" ? "Görüntü istendi · Skor bekleniyor" : "İstek kabul edildi · Görüntünün istenmesi bekleniyor"
            return
        }
        if let id = update.sampleFailure, screenCompanion.pending == id {
            screenCompanion.trace.mark(id,"Örnek başarısız: "+(update.sampleStage ?? "timeout"))
            stopCompanion()
            screenItem.title = ["not_read":"Görüntü aracı çağrılmadı","no_score":"Görüntü istendi, skor dönmedi","delivery":"İstek teslim edilemedi","unpaired":"Etkin eşleşme bulunamadı"][update.sampleStage ?? ""] ?? "Eşlik zaman aşımı"
            return
        }
        if screenCompanion.enabled && (update.paired == false || update.online == false) { stopCompanion() }
        if let text=update.instruction {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text,forType:.string)
        }
        if let error=update.connectionError {
            let alert=NSAlert(); alert.messageText="Natasha bağlantısı"; alert.informativeText=error; alert.runModal()
        }
        if let newValue = update.paired {
            paired = newValue
            demo.stringValue = paired ? "Eşleşti" : "Bağlantı yok"
            if let message = update.message {
                userLine.stringValue = "Sen · " + message.body
                switch message.status {
                case "answered": reply.stringValue = message.answer ?? ""
                case "waiting": reply.stringValue = "İletildi. Yanıt bekleniyor…"
                case "queued": reply.stringValue = "Gönderiliyor…"
                case "failed": reply.stringValue = "Teslim doğrulanamadı."
                default: reply.stringValue = "Bu mesajın bağlantısı kapandı."
                }
            } else {
                reply.stringValue = paired ? "Mesajını yazabilirsin." : "Natasha bağlantısı bekleniyor."
            }
            latest = update.history ?? update.message.map { [$0] } ?? []
            latestHasEarlier=update.hasMore ?? false
            if browsed || pageRequest != nil { rows=mergeHistory(rows,latest) }
            else { rows=latest;hasEarlier=latestHasEarlier }
            if let days=update.days {for item in retentionMenu.items {item.state=item.tag==days ? .on : .off}}
            tunnelOnline = update.online ?? false
            updatePresence()
            let answers=Set(latest.filter { $0.answer != nil }.map { $0.id })
            if let previous=knownAnswers, !answers.subtracting(previous).isEmpty && !expanded && !testMode {
                unread=true
                let content=UNMutableNotificationContent()
                content.title="Natasha"
                content.body="Yeni mesajın var."
                content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:"natasha-reply",content:content,trigger:nil))
            }
            knownAnswers=answers

            // A longer answer is also available to VoiceOver and in the tooltip.
            reply.toolTip = reply.stringValue
            if expanded {
                layout(expand: true)
                let reveal = revealSentID.map { id in rows.contains { $0.id == id } } ?? false
                transcript.display(rows, revealLatest: reveal)
                if reveal { revealSentID = nil }
            }
        }
        if let id = update.accepted, id == sendingID {
            clearAttachment()
            if input.string.trimmingCharacters(in: .whitespacesAndNewlines) == submittedText {
                input.string = ""
            }
            sendingID = nil
        }
        if let id = update.rejected, id == sendingID {
            revealSentID = nil
            sendingID = nil
            reply.stringValue = update.error ?? "Mesaj sıraya alınamadı."
            reply.isHidden = false
            transcript.isHidden = true
        }
    }

    func disconnected() {
        stopCompanion()
        paired = false
        sendingID = nil
        demo.stringValue = "Çevrimdışı"
        reply.stringValue = "Yerel bağlantı kapalı."
    }

    let screenCompanion = ScreenCompanion()
    let screenItem = NSMenuItem()
    var drawSample:String?
    weak var drawImage:NSImage?
    private var timingWindow:NSWindow?
    private var timingText:NSTextView?
    private var timingRefresh=false
    func refreshTimingSoon() {
        guard timingWindow?.isVisible==true,!timingRefresh else{return}
        timingRefresh=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
            guard let self else{return};self.timingRefresh=false
            if self.timingWindow?.isVisible==true {self.timingText?.string=self.screenCompanion.trace.report()}
        }
    }
    @objc func saveTiming() {
        let save=NSSavePanel();save.nameFieldStringValue="Natasha-zaman-cizelgesi.txt"
        guard save.runModal() == .OK,let url=save.url else{return}
        do {try screenCompanion.trace.report().write(to:url,atomically:true,encoding:.utf8)}
        catch {problem("Zaman çizelgesi kaydedilemedi.")}
    }
    @objc func showTiming() {
        if timingWindow==nil {
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:840,height:540),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.title="Eşlik zaman çizelgesi";window.isReleasedWhenClosed=false;window.minSize=NSSize(width:560,height:300)
            let view=window.contentView!
            let save=NSButton(title:"Raporu kaydet…",target:self,action:#selector(saveTiming))
            save.frame=NSRect(x:12,y:8,width:138,height:30);view.addSubview(save)
            let scroll=NSScrollView(frame:NSRect(x:0,y:46,width:840,height:494))
            scroll.autoresizingMask=[.width,.height];scroll.hasVerticalScroller=true
            let text=NSTextView(frame:scroll.bounds)
            text.isEditable=false;text.isSelectable=true;text.isVerticallyResizable=true;text.autoresizingMask=[.width]
            text.font=NSFont.monospacedSystemFont(ofSize:12,weight:.regular);text.textContainerInset=NSSize(width:12,height:8)
            scroll.documentView=text;view.addSubview(scroll);timingWindow=window;timingText=text;window.center()
        }
        timingText?.string=screenCompanion.trace.report()
        NSApp.activate(ignoringOtherApps:true);timingWindow?.makeKeyAndOrderFront(nil)
    }
    let screenResult = NSMenuItem(title:"Son yorum: —",action:nil,keyEquivalent:"")
    let intervalMenu = NSMenu(title:"Yorumlama aralığı")
    @objc func chooseScreenInterval(_ item:NSMenuItem) {
        screenCompanion.setInterval(item.tag)
        if !testMode { UserDefaults.standard.set(screenCompanion.interval,forKey:"screenIntervalSeconds") }
        for option in intervalMenu.items { option.state = option.tag == screenCompanion.interval ? .on : .off }
    }
    var disabledReactions=Set<Int>()
    var screenOnly=false
    @objc func toggleReaction(_ sender:NSMenuItem) {
        let id=sender.tag
        if disabledReactions.contains(id) { disabledReactions.remove(id) } else { disabledReactions.insert(id) }
        sender.state=disabledReactions.contains(id) ? .off : .on
        if !testMode {UserDefaults.standard.set(Array(disabledReactions).sorted(),forKey:"excludedScreenReactions")}
        renderDrawnMotion(now:ProcessInfo.processInfo.systemUptime)
    }
    func setScreenOnly(_ active:Bool) {
        guard screenOnly != active || active else{return}
        screenOnly=active;workStreak=0;reactionMood=nil;reactionWork=false;reactionSample=nil
        selectedMood=nil;destination=nil;destinationScreen=nil;verticalStart=nil
        resetLeisure()
        layout(expand:expanded)
        renderDrawnMotion(now:ProcessInfo.processInfo.systemUptime)
    }
    var workStreak = 0
    var reactionStart = 0.0
    var reactionMood:Int?
    var reactionWork = false
    var reactionSample:String?
    /// Drops the selected reaction and timestamps the cause on the sample that produced it.
    func clearReaction(_ event:String) {
        if let id=reactionSample, reactionMood != nil || reactionWork {screenCompanion.trace.mark(id,event)}
        reactionSample=nil;reactionMood=nil;reactionWork=false
    }

    func stopCompanion() {
        drawSample=nil;drawImage=nil
        screenCompanion.stop()
        screenResult.title="Son yorum: —"; workStreak = 0; reactionMood = nil; reactionWork = false; reactionSample = nil
    }
    @objc func stopScreenSharing(_ note:Notification) { stopCompanion() }
    @objc func toggleCompanion() {
        if screenCompanion.enabled { stopCompanion(); return }
        let alert = NSAlert()
        alert.messageText = "Natasha hangi ekrana eşlik etsin?"
        alert.informativeText = "Seçtiğin ekranın veya pencerenin küçültülmüş görüntüsü yaklaşık \(screenCompanion.interval) saniyede bir yorumlanmak üzere ChatGPT’ye sunulur. Tüm ekranda görünen diğer pencereler ve bildirimler de görüntüye girebilir. Sağ tık → Ayarlar’dan kapatabilirsin."
        guard paired && tunnelOnline else {
            alert.messageText = "Önce Natasha sohbetine bağlan"; alert.informativeText = "Eşlik için etkin bir tünel ve eşleşme gerekiyor."; alert.runModal(); return
        }
        alert.addButton(withTitle:"Ekran veya pencere seç…"); alert.addButton(withTitle:"Vazgeç")
        alert.addButton(withTitle:"Test kartıyla sına")
        alert.informativeText += " Test kartı seçeneği yalnızca uygulamanın çizdiği örneği gönderir."
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn { screenCompanion.selectContent() }
        if choice == .alertThirdButtonReturn { screenCompanion.testConnection() }
    }
    /// The score as received, noted before any check of whether it still describes the screen.
    func arrived(_ score:BridgeUpdate.SampleScore,_ source:ReactionDecision.Source) {
        screenCompanion.trace.note(score.sample_id,"Gelen skor",ReactionDecision.arrival(score,source))
    }
    func react(_ score:BridgeUpdate.SampleScore) {
        let trace=screenCompanion.trace
        trace.mark(score.sample_id,"Skor uygulamaya ulaştı")
        arrived(score,.remote)
        guard screenCompanion.pending==score.sample_id else {
            trace.mark(score.sample_id,"Geç kalan skor yok sayıldı")
            trace.note(score.sample_id,"Geçerlilik","geç kaldı; bekleyen örnek değil → uygulanmadı");return
        }
        let timing=screenCompanion.timing
        screenCompanion.validateScore(score.sample_id,apply:{ [weak self] in
            guard let self,self.screenCompanion.accepts(score.sample_id) else{return}
            if self.screenCompanion.testing {
                trace.mark(score.sample_id,"Test kartı tamamlandı");trace.note(score.sample_id,"Sonuç","test kartı; tepki uygulanmaz")
                self.stopCompanion();self.screenItem.title="Test başarılı · Ekrana eşlik et…";return
            }
            self.screenCompanion.remember(score)
            self.applyReaction(score,timing:timing)
        },stale:{ [weak self] in self?.staleScore(score.sample_id,timing:timing) })
    }
    func staleScore(_ id:String,timing:String) {
        screenCompanion.trace.note(id,"Geçerlilik","ekran değişti; skor eski kareye ait → uygulanmadı")
        screenCompanion.trace.note(id,"Sonuç","tepki yok; çalışma serisi "+String(workStreak)+"/2 → 0/2")
        clearReaction("Ekran değişti; seçili tepki bırakıldı");workStreak=0
        screenResult.title="Eski kare atlandı · "+timing
    }
    func applyReaction(_ score:BridgeUpdate.SampleScore,timing:String) {
        let decision=ReactionDecision(score,streak:workStreak,hidden:mode == .hidden,unread:unread && !expanded,disabled:disabledReactions)
        workStreak=decision.streak;reactionWork=decision.working;reactionMood=decision.mood
        reactionSample=score.sample_id
        reactionStart=ProcessInfo.processInfo.systemUptime
        if (reactionMood != nil || reactionWork), passageFrame != nil, mode == .fixed, !manualRest, selectedMood==nil, classicSelection==nil, !unread, !expanded, destination==nil,pickers.isEmpty {
            resetLeisure()
        }
        let tone=ReactionDecision.tones[score.tone] ?? "belirsiz"
        let activity=ReactionDecision.activities[score.activity] ?? "belirsiz"
        let state=decision.state
        screenResult.title="Son yorum: "+tone+" %"+String(Int(score.tone_score*100))+" · "+activity+" %"+String(Int(score.activity_score*100))
        screenResult.title += " · "+timing+" · "+state
        for (title,text) in [("Ton",decision.tone),("Etkinlik",decision.activity),("Sonuç",decision.result)] {screenCompanion.trace.note(score.sample_id,title,text)}
        screenCompanion.trace.mark(score.sample_id,"Tepki kararı: "+state)
        if let old=drawSample {screenCompanion.trace.mark(old,"Çizimden önce yeni karar geldi")}
        drawImage=nil;drawSample = screenOnly && state=="Tepki gösteriliyor" ? score.sample_id : nil
        renderDrawnMotion(now:reactionStart)
    }
    func applicationWillTerminate(_ notification: Notification) {
        stopCompanion()
        bridge.finish()
    }

    func runChecks() {
        func screenFixture(_ lines:[String])->CGImage {
            let card=NSImage(size:NSSize(width:900,height:540),flipped:false) { rect in
                NSColor.white.setFill();rect.fill()
                for (index,line) in lines.enumerated() {
                    (line as NSString).draw(at:NSPoint(x:80,y:450-50*index),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:24,weight:.regular),.foregroundColor:NSColor.black])
                }
                return true
            }
            return card.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        }
        let codeCard=screenFixture(["import Foundation","class Scheduler","func executeTask","let configuration = options","var pending = queue","return result"])
        let start=ScreenTiming.now
        precondition(LocalCodeScene.detect(codeCard))
        print(String(format:"PASS · synthetic code recognition: %.3f s",ScreenTiming.now-start))
        precondition(!LocalCodeScene.detect(screenFixture(["A family photo","Open gallery"])))
        var recent=RecentScreenScores()
        let digest=SHA256.hash(data:Data([1]))
        recent.store(.init(sample_id:"a",activity:"other",tone:"sad",activity_score:1,tone_score:1),hash:digest,now:0)
        precondition(recent.get(digest,id:"b",now:299)?.sample_id=="b")
        precondition(recent.get(digest,id:"b",now:300)==nil)
        precondition(recent.get(SHA256.hash(data:Data([2])),id:"b",now:10)==nil)

        precondition(ScreenCompanion.pickerModes.contains(.singleDisplay) && ScreenCompanion.pickerModes.contains(.singleWindow))
        for seconds in ScreenCompanion.intervals {
            intervalMenu.performActionForItem(at:intervalMenu.indexOfItem(withTag:seconds))
            precondition(screenCompanion.interval == seconds)
            precondition(intervalMenu.items.filter { $0.state == .on }.map { $0.tag } == [seconds])
        }
        screenCompanion.setInterval(0)
        precondition(screenCompanion.interval == 300)
        let dark=[UInt8](repeating:0,count:32*24*4)
        var changed=dark
        changed[0]=255
        precondition(!ScreenCompanion.different(dark,changed))
        precondition(ScreenCompanion.different(dark,[UInt8](repeating:230,count:dark.count)))
        for (tone,id) in [("sad",1),("embarrassed",8)] {
            applyReaction(.init(sample_id:"fixture",activity:"other",tone:tone,activity_score:0.8,tone_score:0.80),timing:"Test")
            precondition(reactionMood==id && !reactionWork)
        }
        let savedMode=mode
        mode = .fixed
        passageFrame=10
        applyReaction(.init(sample_id:"fixture",activity:"other",tone:"sad",activity_score:0.9,tone_score:0.9),timing:"Test")
        precondition(passageFrame==nil)
        manualRest=true;passageFrame=10
        applyReaction(.init(sample_id:"fixture",activity:"other",tone:"sad",activity_score:0.9,tone_score:0.9),timing:"Test")
        precondition(passageFrame==10)
        resetLeisure();mode=savedMode
        stopCompanion()
        print("PASS · stable vs changed scene signatures and independent sad/embarrassed reaction scores")
        func decide(_ tone:String,_ toneScore:Double,_ activity:String,_ activityScore:Double,streak:Int=0,hidden:Bool=false,unread:Bool=false,off:Set<Int>=[])->ReactionDecision {
            ReactionDecision(.init(sample_id:"decision",activity:activity,tone:tone,activity_score:activityScore,tone_score:toneScore),streak:streak,hidden:hidden,unread:unread,disabled:off)
        }
        let under=decide("embarrassed",0.74,"other",0.9),over=decide("embarrassed",0.75,"other",0.9)
        precondition(under.mood==nil && under.outcome == .idle && over.mood==8 && over.outcome == .mood(8))
        precondition(decide("embarrassed",0.7499,"other",0.9).tone=="utanmış 0.749 < 0.750 → eşik altı")
        let once=decide("unknown",0,"work",0.75),twice=decide("unknown",0,"work",0.75,streak:once.streak)
        precondition(once.streak==1 && once.outcome == .idle && twice.streak==2 && twice.outcome == .work)
        precondition(decide("unknown",0,"work",0.74,streak:1).streak==0 && decide("unknown",0,"other",1,streak:2).streak==0 && decide("unknown",0,"work",1,streak:2).streak==2)
        precondition(decide("sad",0.9,"other",0.9,off:[1]).outcome == .disabled && decide("sad",0.9,"other",0.9,off:[-1]).outcome == .mood(1))
        precondition(decide("sad",0.9,"work",0.9,streak:1,off:[1]).outcome == .work && decide("sad",0.9,"work",0.9,streak:1,off:[1,-1]).outcome == .disabled)
        precondition(decide("sad",0.9,"other",0.9,hidden:true).outcome == .hidden && decide("sad",0.9,"other",0.9,unread:true).outcome == .unread)
        precondition(decide("neutral",1,"other",1,hidden:true,unread:true,off:[1]).outcome == .idle)
        let trace=screenCompanion.trace
        let diagnosisMode=mode
        mode = .fixed
        func diagnose(_ id:String,_ tone:String,_ toneScore:Double,_ activity:String,_ activityScore:Double,_ source:ReactionDecision.Source = .remote)->[String] {
            let score=BridgeUpdate.SampleScore(sample_id:id,activity:activity,tone:tone,activity_score:activityScore,tone_score:toneScore)
            trace.begin(id,"Sentetik skor")
            arrived(score,source);applyReaction(score,timing:"Test")
            return trace.diagnosis(id)
        }
        var explained=[diagnose("diagnosis-neutral","neutral",0.99,"other",0.9),diagnose("diagnosis-under","embarrassed",0.74,"other",0.9)]
        precondition(reactionMood==nil && explained[0].last=="Sonuç: animasyon yok (nötr ton, çalışma değil)" && explained[1].contains("Ton: utanmış 0.740 < 0.750 → eşik altı"))
        explained.append(diagnose("diagnosis-work","neutral",0.99,"work",0.75,.local))
        precondition(workStreak==1 && !reactionWork && explained[2][0].hasPrefix("Gelen skor: yerel kod") && explained[2].contains("Etkinlik: çalışma 0.750 ≥ 0.750 → seri 0/2 → 1/2; ikinci ardışık sonuç bekleniyor"))
        disabledReactions=[8]
        explained.append(diagnose("diagnosis-off","embarrassed",0.75,"other",0.9,.cache))
        precondition(reactionMood==8 && workStreak==0 && explained[3][0].hasPrefix("Gelen skor: önbellek") && explained[3].last=="Sonuç: bastırıldı; utanmış animasyonu kullanıcı tarafından kapalı")
        disabledReactions=[]
        precondition(diagnose("diagnosis-on","embarrassed",0.75,"work",0.9).last=="Sonuç: utanmış gösteriliyor" && workStreak==1)
        trace.begin("diagnosis-stale","Sentetik skor")
        arrived(.init(sample_id:"diagnosis-stale",activity:"work",tone:"sad",activity_score:0.9,tone_score:0.9),.remote)
        staleScore("diagnosis-stale",timing:"Test")
        explained.append(trace.diagnosis("diagnosis-stale"))
        precondition(workStreak==0 && reactionMood==nil && !reactionWork && explained[4].dropFirst()==["Geçerlilik: ekran değişti; skor eski kareye ait → uygulanmadı","Sonuç: tepki yok; çalışma serisi 1/2 → 0/2"])
        precondition(Set(explained.map { $0.last!.filter { !$0.isNumber } }).count==5)
        trace.begin("diagnosis-late","Sentetik skor")
        react(.init(sample_id:"diagnosis-late",activity:"LEAK-A",tone:"LEAK-T",activity_score:0.9,tone_score:0.9))
        precondition(trace.diagnosis("diagnosis-late")==["Gelen skor: MCP · ton belirsiz 0.900 · etkinlik belirsiz 0.900","Geçerlilik: geç kaldı; bekleyen örnek değil → uygulanmadı"])
        let diagnosed=trace.report()
        precondition(!diagnosed.contains("diagnosis-") && !diagnosed.contains("LEAK") && diagnosed.contains("\n  Gelen skor: MCP · ton nötr 0.990 · etkinlik diğer 0.900\n"))
        precondition(diagnosed.components(separatedBy:"Ekran değişti; seçili tepki bırakıldı").count==2)
        mode=diagnosisMode;stopCompanion()
        let checked=ScreenCompanion()
        checked.output = { _,_ in }
        checked.testConnection()
        let card=checked.pending!
        var accepted=0
        checked.trace.begin("closed","Sentetik skor")
        checked.validateScore("closed",apply:{accepted += 10},stale:{})
        checked.validateScore(card,apply:{accepted += 1},stale:{})
        precondition(accepted==1 && checked.trace.diagnosis(card)==["Geçerlilik: test kartı → kabul"] && checked.trace.diagnosis("closed")==["Geçerlilik: bekleyen örnek kapandı → uygulanmadı"])
        checked.stop()
        let bounded=ScreenTiming()
        bounded.note("0","Sonuç","kayıtsız")
        for n in 0...40 {
            bounded.begin(String(n),"Sentetik")
            for text in ["taslak",n==0 ? "ilk" : "sonraki"] {bounded.note(String(n),"Sonuç",text)}
        }
        let kept=bounded.report()
        precondition(bounded.diagnosis("0").isEmpty && bounded.diagnosis("40")==["Sonuç: sonraki"] && kept.components(separatedBy:"\nÖrnek #").count==41)
        precondition(!kept.contains("kayıtsız") && !kept.contains("taslak") && !kept.contains("ilk"))
        print("PASS · reaction diagnosis: 0.74/0.75 boundary, work 1/2 then 2/2, switched-off animation, changed screen, late score; 40-sample bound, no ids or received text")
        disabledRest=Set(sceneNames.indices)
        precondition(nextAutomaticScene()==nil)
        disabledRest.remove(3);precondition(nextAutomaticScene()==3)
        disabledRest=[]
        let priorMode=mode
        mode = .roam
        setScreenOnly(true)
        precondition(!canChooseScene && restScene == -1)
        for _ in 0..<400 {updateLeisure();stepMotion()}
        precondition(destination == nil && passageFrame == nil && badge.image === moodPoses[15])
        screenCompanion.trace.begin("synthetic-draw","Sentetik tepki başladı")
        applyReaction(.init(sample_id:"synthetic-draw",activity:"other",tone:"sad",activity_score:0.9,tone_score:0.9),timing:"Test")
        let drawn=badge.bitmapImageRepForCachingDisplay(in:badge.bounds)!
        badge.cacheDisplay(in:badge.bounds,to:drawn)
        let report=screenCompanion.trace.report()
        precondition(report.contains("AppKit ilk tepki karesini çizdi") && !report.contains("synthetic-draw"))
        print("PASS · native score decision through actual AppKit draw callback")
        reactionMood=8;reactionStart=0
        precondition(renderCompanion(now:100) && badge.image === moodPoses[8])
        let toggle=NSMenuItem();toggle.tag=8;toggleReaction(toggle)
        precondition(badge.image === moodPoses[15])
        toggleReaction(toggle);setScreenOnly(false);mode=priorMode
        print("PASS · exclusive screen idle, roam suppression, persistent pose and per-reaction switch")
        let isolated = ScreenCompanion()
        var sent = 0
        isolated.output = { _,_ in sent += 1 }
        isolated.testConnection()
        let pending = isolated.pending
        isolated.setInterval(15)
        isolated.sample()
        precondition(pending != nil && isolated.pending == pending && sent == 1)
        isolated.stop()
        print("PASS · display/window picker configuration, interval menu and pending sample")

        precondition(!expanded && !panel.isVisible && frames.count == 6)
        func avatarOnScreen() -> NSRect {
            panel.convertToScreen(badge.convert(badge.bounds, to: nil))
        }
        let restingFrame = avatarOnScreen()
        precondition(restingFrame.size == avatarSize)
        func avatarPixels() -> Data {
            let bitmap = badge.bitmapImageRepForCachingDisplay(in: badge.bounds)!
            badge.cacheDisplay(in: badge.bounds, to: bitmap)
            let bytes = Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            precondition(bytes.contains { $0 != 0 }, "Empty avatar rendering")
            return bytes
        }
        for frame in frames {
            badge.image = frame
            let normal = avatarPixels()
            badge.highlight(true)
            precondition(badge.isHighlighted)
            precondition(avatarPixels() == normal, "Pressed avatar pixels differ")
            badge.highlight(false)
            precondition(avatarPixels() == normal, "Released avatar pixels differ")
        }
        badge.image = frames[index]
        print("PASS · six nonempty idle frames pixel-identical before, during and after press")
        badge.performClick(nil)
        precondition(avatarOnScreen() == restingFrame)
        precondition(expanded && !bubble.isHidden && panel.firstResponder === input)
        for sample in ["", "metin", "iki\nsatır", "son\n"] {
            input.string = sample
            input.setSelectedRange(NSRange(location:(sample as NSString).length,length:0))
            precondition(input.caretRect().map { input.bounds.intersects($0) && $0.height > 5 } == true, "caret geometry")
        }
        input.selectAll(nil)
        precondition(input.caretRect() == nil)
        print("PASS · caret in empty and multiline drafts, hidden for selection")
        let board = NSPasteboard.withUniqueName()
        input.shortcutPasteboard = board
        func press(_ ch:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = .command) {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,
                windowNumber:panel.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,
                isARepeat:false,keyCode:code)!
            if flags.contains(.command) { precondition(panel.performKeyEquivalent(with:event)) }
            else { input.keyDown(with:event) }
        }
        input.string = "İlk taslak 🌙"
        press("a",0)
        precondition(input.selectedRange() == NSRange(location:0,length:(input.string as NSString).length))
        press("c",8)
        precondition(board.string(forType:.string) == input.string)
        board.clearContents()
        board.setString("Yeni metin",forType:.string)
        press("v",9)
        precondition(input.string == "Yeni metin")
        input.undoManager?.removeAllActions()
        press("a",0)
        press("x",7)
        precondition(input.string.isEmpty && board.string(forType:.string) == "Yeni metin")
        press("z",6)
        precondition(input.string == "Yeni metin")
        input.setSelectedRange(NSRange(location:10,length:0))
        let originalSubmit = input.submitAction
        var submissions = 0
        input.submitAction = { submissions += 1 }
        press("\r",36,.shift)
        precondition(input.string == "Yeni metin\n" && submissions == 0)
        press("\r",36,[])
        precondition(submissions == 1 && input.string == "Yeni metin\n")
        input.submitAction = originalSubmit
        input.shortcutPasteboard = nil
        board.releaseGlobally()
        print("PASS · focused composer: select all, copy, paste, cut, undo, Shift+Enter and Enter")
        input.string = "Bir örnek"
        submit()
        precondition(input.string == "Bir örnek" && userLine.stringValue.isEmpty)
        // Exercise the same decoder and UI callback with explicitly synthetic data.
        let fixture = #"{"paired":true,"message":{"id":"test","body":"Bir örnek","status":"answered","answer":"Sınama yanıtı"}}"#
        apply(try! JSONDecoder().decode(BridgeUpdate.self, from: Data(fixture.utf8)))
        precondition(userLine.stringValue == "Sen · Bir örnek" && reply.stringValue == "Sınama yanıtı")
        let long = String(repeating:"Natasha uzun mesaj testi 🌙 ", count:480)
        let packet: [String:Any] = ["paired":true,"history":[["id":"long","body":long,"answer":long,"status":"answered"]]]
        apply(try! JSONDecoder().decode(BridgeUpdate.self,from:JSONSerialization.data(withJSONObject:packet)))
        let views = transcript.page.subviews.compactMap { $0 as? NSTextView }
        precondition(views.count == 2 && views.allSatisfy { $0.string == long && $0.frame.height > 400 })
        precondition(transcript.page.frame.height > transcript.contentSize.height)
        transcript.contentView.scroll(to: .zero)
        revealSentID = "outgoing-test"
        let own: [String:Any] = ["paired":true,"history":[["id":"long","body":long,"answer":long,"status":"answered"],["id":"outgoing-test","body":"Son mesaj","status":"queued"]]]
        apply(try! JSONDecoder().decode(BridgeUpdate.self,from:JSONSerialization.data(withJSONObject:own)))
        precondition(revealSentID == nil && transcript.contentView.bounds.maxY >= transcript.page.frame.height-2)
        transcript.contentView.scroll(to: .zero)
        apply(try! JSONDecoder().decode(BridgeUpdate.self,from:JSONSerialization.data(withJSONObject:own)))
        precondition(transcript.contentView.bounds.minY == 0)
        precondition(walking.count == 24 && running.count == 4 && phone.count == 6 && resting.map { $0.count } == [36,6,6,6,6,6,6,9])
        print("PASS · own outgoing bubble revealed from top, repeated update preserves reading position")
        for style: NSScroller.Style in [.overlay,.legacy] {
            transcript.scrollerStyle = style
            transcript.tile()
            transcript.display(rows)
            let rightEdge = transcript.contentSize.width - (style == .overlay ? 18 : 0)
            precondition(transcript.surfaces.values.allSatisfy { $0.frame.maxX <= rightEdge })
        }
        let savedHistory = rows
        for style: NSScroller.Style in [.overlay,.legacy] {
            transcript.scrollerStyle = style
            rows = []
            transcript.display(rows)
            transcript.tile()
            collapse()
            rows = (0..<22).map { i in
                BridgeUpdate.Message(id:"open-\(i)",body:"Bildirim denemesi 1-2",status:"answered",created:Double(i),answered_at:nil,typing_until:nil,answer:"Tamam")
            }
            show()
            let key = "open-21/me"
            let initial = transcript.surfaces[key]!.frame
            transcript.tile()
            transcript.layoutSubtreeIfNeeded()
            let scroller = transcript.verticalScroller!
            let rail = transcript.page.convert(scroller.bounds,from:scroller)
            precondition(initial.maxX <= rail.minX-2, "Opening bubble overlaps scroller: \(style.rawValue) \(initial) \(rail) \(scroller.frame)")
            precondition(initial.contains(transcript.icons[key]!.frame), "Opening receipt clipped")
            transcript.display(rows)
            precondition(initial == transcript.surfaces[key]!.frame, "Second update moved opening bubble")
        }
        // Use the same update path as a page delivered by the helper.
        transcript.contentView.scroll(to:NSPoint(x:0,y:30))
        let key="open-0/me"
        let y=transcript.surfaces[key]!.frame.minY-transcript.contentView.bounds.minY
        pageRequest="test-page"
        apply(try! JSONDecoder().decode(BridgeUpdate.self,from: Data(#"{"request":"test-page","page":[{"id":"earlier","side":0,"created":-10,"body":"test","status":"answered","media":"image/png"}],"hasMore":false}"#.utf8)))
        precondition(abs(transcript.surfaces[key]!.frame.minY-transcript.contentView.bounds.minY-y)<1)
        precondition(transcript.fileButtons["earlier/me"] != nil && !hasEarlier && pageRequest==nil)
        browsed=false
        rows = savedHistory
        print("PASS · older page keeps visible bubble anchored and exposes its attachment")
        print("PASS · empty to overflowing history on open, fixed bubble and receipt before and after scroller tiling")
        transcript.scrollerStyle = NSScroller.preferredScrollerStyle
        for (state,expected) in [("queued",ReceiptMark.sending),("sent",.sent),("waiting",.delivered),("answered",.read)] {
            let row = BridgeUpdate.Message(id:"icon",body:"Örnek",status:state,created:1,answered_at:nil,typing_until:nil,answer:nil)
            transcript.display([row])
            let icon = transcript.icons["icon/me"]!
            precondition(icon.mark == expected && icon.frame.minX >= transcript.receipts["icon/me"]!.frame.maxX)
        }
        transcript.display(rows)
        print("PASS · overlay and legacy scrollbar clearance, nested receipt marks and label spacing")
        print("PASS · both long messages wrap in scrollable history")
        if CommandLine.arguments.contains("--preview") {
            let now=Date().timeIntervalSince1970
            input.string = ""
            let preview:[[String:Any]]=[
                ["id":"one","created":now-300,"body":"Biraz önce nerede kalmıştık?","answered_at":now-290,"answer":"Balonun üstünde çalışıyorduk. Son mesajlar artık burada.","status":"answered"],
                ["id":"two","created":now,"body":"Harika. Buradan devam edelim.","status":"waiting"]
            ]
            apply(try! JSONDecoder().decode(BridgeUpdate.self,from:JSONSerialization.data(withJSONObject:["paired":true,"online":true,"history":preview])))
            let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
            root.cacheDisplay(in:root.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Sohbet.png"))
            print("PASS · synthetic chat rendered")
        }
        func typingSample(_ status:String,_ until:Double,_ answer:String? = nil) {
            var row:[String:Any] = ["id":"indicator","body":long,"status":status,"typing_until":until]
            if let answer=answer { row["answer"]=answer }
            let data=try! JSONSerialization.data(withJSONObject:["paired":true,"history":[row]] as [String:Any])
            apply(try! JSONDecoder().decode(BridgeUpdate.self,from:data))
        }
        let future=Date().timeIntervalSince1970+30
        for status in ["queued","waiting"] {
            typingSample(status,future)
            draftFiles=["a.jpg","b.jpg","c.jpg"].map{DraftAttachment(name:$0,mime:"image/jpeg",data:Data([1]))}
            refreshAttachments()
            let remove=attachmentRows.subviews.compactMap{$0 as? NSButton}.first{$0.tag==1}!
            remove.performClick(nil)
            precondition(draftFiles.map{$0.name}==["a.jpg","c.jpg"] && attach.action == #selector(attachFile) && attach.isEnabled)
            let indicator=typingLine.convert(typingLine.bounds,to:bubble)
            transcript.contentView.scroll(to:.zero)
            precondition(indicator==typingLine.convert(typingLine.bounds,to:bubble) && indicator.minY>=attachmentList.frame.maxY)
            clearAttachment()
            precondition(!typingLine.isHidden && !bubble.isHidden && typingLine.superview === footerDock)
            precondition(bubble.bounds.contains(typingLine.frame) && typingLine.frame.minY >= composer.frame.maxY)
            precondition(typingLine.frame.maxY <= transcript.frame.minY)
            let bitmap=typingLine.bitmapImageRepForCachingDisplay(in:typingLine.bounds)!
            typingLine.cacheDisplay(in:typingLine.bounds,to:bitmap)
            var painted=0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB), c.alphaComponent>0.6 && c.redComponent<0.75 && abs(c.redComponent-c.blueComponent)<0.1 { painted += 1 }
                }
            }
            precondition(painted > 50, "Missing rendered indicator glyphs")
        }
        typingSample("waiting",future-40)
        precondition(typingLine.isHidden)
        typingSample("answered",future,"Test")
        precondition(typingLine.isHidden)
        print("PASS · visible typing glyphs above composer at scroll top, queued/waiting, expiration and answer")
        input.string = "Taslak"
        collapse()
        precondition(!expanded && bubble.isHidden && avatarOnScreen() == restingFrame)
        show()
        precondition(input.string == "Taslak" && panel.firstResponder === input && !panel.isVisible)
        for _ in 0..<6 { timer?.fire() }
        precondition(index == 0 && badge.image != nil && waving.count == 4 && phone.count == 6)
        print("PASS · bubble open, text focus, offline draft, reply rendering, collapse, draft restore, six idle frames")
        go(to: NSPoint(x: area.minX+52, y: area.minY+63), on: NSScreen.main)
        let target = destination!
        stepMotion()
        precondition(runsToTarget && (badge.image === running[0] || badge.image === runningLeft[0]))
        for _ in 0..<12000 { stepMotion() }
        precondition(anchor == target && destination == nil && mode == .fixed)
        precondition(drop.count == 5 && zipPose != nil)
        for rise: CGFloat in [150,-150,50,-50] {
            let start = anchor!
            let newPoint = confined(NSPoint(x:start.x+12,y:start.y+rise))
            go(to:newPoint,on:NSScreen.main)
            var zipped = false, landed = false
            for _ in 0..<100 where destination != nil {
                let before = anchor!
                stepMotion()
                if before.x != newPoint.x { precondition(anchor!.y == before.y) }
                if verticalStart != nil { precondition(anchor!.x == newPoint.x) }
                zipped = zipped || badge.image === zipPose
                landed = landed || badge.image === drop.last
            }
            precondition(anchor == newPoint && (rise < -90 ? landed : zipped))
        }
        func mouse(_ type:NSEvent.EventType,_ position:NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:panel.convertPoint(fromScreen:position),modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        let original = anchor!
        let draggedTo = confined(NSPoint(x:original.x+32,y:original.y+22))
        badge.mouseDown(with:mouse(.leftMouseDown,original))
        badge.mouseDragged(with:mouse(.leftMouseDragged,draggedTo))
        badge.mouseUp(with:mouse(.leftMouseUp,draggedTo))
        precondition(anchor == draggedTo && !expanded)
        badge.mouseDown(with:mouse(.leftMouseDown,draggedTo))
        badge.mouseUp(with:mouse(.leftMouseUp,draggedTo))
        precondition(expanded)
        collapse()
        print("PASS · level walk, upward and downward zip, acrobatic drop and landing, AppKit drag versus click")
        let parked = avatarOnScreen()
        show()
        precondition(avatarOnScreen() == parked && area.contains(panel.frame))
        setMode(.roam)
        stepMotion()
        show()
        let paused = anchor
        stepMotion()
        precondition(anchor == paused)
        setMode(.peek)
        ticks = 12
        stepMotion()
        let head = panel.frame.height
        unread = true
        stepMotion()
        precondition(head < panel.frame.height && panel.frame.height < avatarSize.height)
        setMode(.hidden)
        precondition(!panel.isVisible)
        show()
        precondition(expanded && mode == .fixed)
        precondition(avatarScale == 2)
        chooseSize(sizeMenu.items[0])
        precondition(avatarSize == NSSize(width:80,height:116))
        chooseSize(sizeMenu.items.last!)
        precondition(avatarSize == NSSize(width:160,height:232))
        setMode(.fixed)
        unread = false
        let home = anchor
        restTicks = holdTicks-1
        timer?.fire()
        precondition(passageFrame == 0)
        for _ in 0..<105 { advancePassage() }
        precondition(panel.alphaValue < 0.01 && anchor == home)
        for _ in 0..<47 { advancePassage() }
        precondition(passageFrame == nil && anchor == home && holdTicks >= 1060)
        timer?.fire()
        precondition(resting[restScene].contains { $0 === badge.image })
        restTicks = holdTicks-1
        timer?.fire()
        for _ in 0..<92 { advancePassage() }
        precondition(passageFrame == 92)
        unread = true
        timer?.fire()
        precondition(passageFrame == nil && panel.alphaValue == 1 && anchor == home)
        precondition(phone.contains { $0 === badge.image })
        unread = false
        setMode(.fixed)
        let startX = area.midX
        let startPoint = NSPoint(x:startX,y:area.midY)
        func travelDistance(running: Bool) -> CGFloat {
            anchor = startPoint
            destination = NSPoint(x:startX+120,y:startPoint.y)
            runsToTarget = running
            for _ in 0..<5 { stepMotion(horizontalOnly:true) }
            precondition(anchor?.y == startPoint.y)
            return anchor!.x-startX
        }
        let strollDistance = travelDistance(running:false)
        let sprintDistance = travelDistance(running:true)
        precondition(sprintDistance > strollDistance*2)
        print("PASS · run travels over twice as far as walk in five horizontal ticks")
        precondition(resting.count == 8 && walking.count == 24)
        setMode(.fixed)
        let scenes = badge.menu!.item(withTitle:"Bekleme sahnesi")!.submenu!
        precondition(scenes === sceneMenu)
        for scene in [3,1,0,4,2,5,6,7] {
            scenes.update()
            scenes.performActionForItem(at:scenes.indexOfItem(withTag:scene))
            precondition(passageTarget == scene && passageFrame == 0)
            for _ in 0..<152 { advancePassage() }
            precondition(restScene == scene && passageTarget == nil)
            menuNeedsUpdate(scenes)
            precondition(scenes.item(withTag:scene)?.state == .on)
        }
        // Compare actual alpha outlines of the incoming drawing just before and at each cut.
        func outline(_ image:NSImage) -> NSRect {
            let canvas = NSImage(size:NSSize(width:160,height:232),flipped:false) { bounds in
                let k=min(bounds.width/image.size.width,bounds.height/image.size.height)
                let w=image.size.width*k,h=image.size.height*k
                image.draw(in:NSRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h))
                return true
            }
            let bmp=NSBitmapImageRep(data:canvas.tiffRepresentation!)!
            var box=NSRect.null
            for y in 0..<bmp.pixelsHigh {
                for x in 0..<bmp.pixelsWide where (bmp.colorAt(x:x,y:y)?.alphaComponent ?? 0)>0.5 {
                    box=box.union(NSRect(x:x,y:y,width:1,height:1))
                }
            }
            return box
        }
        for i in exercises.indices {
            let a=exercises[i][0], b=exercises[(i+1)%exercises.count][0]
            let near=outline(dissolvePose(a,b,progress:0.999)), end=outline(b)
            precondition(abs(near.width-end.width)<=3 && abs(near.height-end.height)<=3 &&
                         abs(near.midX-end.midX)<=2 && abs(near.midY-end.midY)<=2)
        }
        print("PASS · eight workout transitions preserve incoming pose bounds at cut")
        for stage in 0..<8 {
            precondition(exercises[stage].count == 12)
            let peak = workoutPeak[stage]
            var visited = [Int]()
            for tick in 0..<280 {
                let image = workoutFrame(at:Double(stage)*12+Double(tick)/100)
                let frame = exercises[stage].firstIndex { $0 === image }!
                if visited.last != frame { visited.append(frame) }
            }
            precondition(visited == Array(0...peak) + Array((1..<peak).reversed()))

        }
        unread = true
        for _ in 0..<7 { updateLeisure() }
        precondition(restScene == workoutScene && workoutAlertTick == 6)
        updateLeisure()
        precondition(restScene == -1 && phone.contains { $0 === badge.image })
        unread = false
        print("PASS · workout menu, eight undistorted held poses, seated phone transition and unread reminder")
        scenes.performActionForItem(at:scenes.indexOfItem(withTag:-1))
        precondition(passageTarget == 0)
        unread = true
        updateLeisure()
        menuNeedsUpdate(scenes)
        precondition(passageFrame == nil && !scenes.item(withTag:-1)!.isEnabled)
        unread = false
        for id in classicNames.indices {
            let item = classicMenu.item(withTag:id)!
            classicMenu.performActionForItem(at:classicMenu.index(of:item))
            precondition(classicSelection == id && badge.image === classics[id][0] && classics[id].count == classicBeats[id].count)
            var elapsed = 0.0
            for (frame,beat) in classicBeats[id].enumerated() {
                renderDrawnMotion(now:classicStart+elapsed+beat/2)
                precondition(badge.image === classics[id][frame])
                elapsed += beat
            }
            renderDrawnMotion(now:classicStart+elapsed+0.01)
            precondition(classicSelection == nil)
        }
        let emotions = badge.menu!.item(withTitle:"Duygular")!.submenu!
        precondition(emotions === moodMenu && moodPoses.count == 16)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for strip in moodMotion { precondition(strip.count == 7) }
            for id in moodNames.indices {
                let entrance = id == 7 ? 0.36 : 0.54
                for n in 1...7 {
                    precondition(moodFrame(id,elapsed:(Double(n)+0.5)*entrance/8) === moodMotion[id][n-1])
                }
            }
            precondition(moodFrame(8,elapsed:0.6) === moodPoses[14] && moodFrame(8,elapsed:1.5) === moodPoses[8])
            precondition(moodFrame(12,elapsed:0.6) === moodPoses[13] && moodFrame(12,elapsed:1.5) === moodPoses[12])
        }
        for id in moodNames.indices {
            emotions.performActionForItem(at:emotions.indexOfItem(withTag:id))
            renderDrawnMotion(now:moodStart+2)
            menuNeedsUpdate(emotions)
            precondition(selectedMood == id && badge.image === moodPoses[id] && emotions.item(withTag:id)?.state == .on)
            restTicks = holdTicks-1
            updateLeisure()
            precondition(passageFrame == nil)
        }
        unread = true
        updateLeisure()
        precondition(phone.contains { $0 === badge.image })
        unread = false
        emotions.performActionForItem(at:emotions.indexOfItem(withTag:-1))
        precondition(selectedMood == nil)
        setMode(.roam)
        menuNeedsUpdate(emotions)
        precondition(emotions.item(withTag:0)?.isEnabled == false)
        print("PASS · all 13 fixed-mode emotions, settled poses, neutral reset and notification priority")
        print("PASS · eight side-consistent exercise cycles and all eleven timed classic sequences through the avatar menu")
        print("PASS · avatar menu selects all eight scenes, marks current scene, wraps Next and prioritizes unread")
        print("PASS · wave, exit to edge, concealed scene change, return to anchor, minimum three-minute scene hold")
        print("PASS · default double size, bounded size menu, idle scene and unread phone priority")
        print("PASS · destination arrival, anchored conversation, roaming pause, peek, unread reveal and hidden restore")
        exit(0)
    }
}

if CommandLine.arguments.contains("--test-trace-clock") {print(ScreenTiming.now);exit(0)}
let headless = CommandLine.arguments.contains("--test") || CommandLine.arguments.contains("--test-transport")
guard let assets = Bundle.main.resourceURL else { exit(2) }
let frames: [NSImage] = (0..<6).compactMap { n in
    NSImage(contentsOf:assets.appendingPathComponent("Classic/0/\(n).png"))
}
guard frames.count == 6 else { print("Avatar kareleri eksik."); exit(2) }
let app = NSApplication.shared
app.setActivationPolicy(headless ? .prohibited : .accessory)
let companion = Companion(frames: frames, testMode: headless)
app.delegate = companion
app.run()
