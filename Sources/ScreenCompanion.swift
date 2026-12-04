import AppKit
import ScreenCaptureKit
import CryptoKit

@available(macOS 14.0, *)
final class ScreenCompanion: NSObject, SCContentSharingPickerObserver {
    var output: ((String,String)->Void)?
    var changed: ((String)->Void)?
    var revoked: (()->Void)?
    private var filter: SCContentFilter?
    private var timer: Timer?
    private var epoch = UUID()
    private var last: SHA256.Digest?
    private var skipped = 0
    private var capturing = false
    private(set) var pending: String?
    private(set) var enabled = false
    func selectWindow() {
        stop()
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        picker.defaultConfiguration = config
        picker.add(self)
        enabled = true
        picker.isActive = true
        picker.present(using:.window)
    }
    func stop() {
        timer?.invalidate(); timer = nil
        if enabled {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
            revoked?()
        }
        enabled = false; pending = nil; filter = nil; last = nil
        skipped = 0; epoch = UUID(); capturing = false
        changed?("Ekrana eşlik et…")
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didCancelFor stream:SCStream?) {
        DispatchQueue.main.async { self.stop() }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        DispatchQueue.main.async { self.stop(); self.changed?("Pencere seçilemedi · Yeniden dene…") }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didUpdateWith filter:SCContentFilter, for stream:SCStream?) {
        DispatchQueue.main.async {
            guard self.enabled else { return }
            self.epoch = UUID(); self.pending = nil; self.revoked?(); self.capturing = false
            self.filter = filter; self.last = nil; self.skipped = 0
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval:45,repeats:true) { _ in self.sample() }
            self.sample()
        }
    }
    func sample() {
        guard enabled, !capturing, let filter = filter else { return }
        let bounds = filter.contentRect
        guard min(bounds.width,bounds.height)>0 else { stop();return }
        let config = SCStreamConfiguration()
        let scale = min(1,960/max(bounds.width,bounds.height))
        config.width = max(2,Int(bounds.width*scale));config.height = max(2,Int(bounds.height*scale))
        config.showsCursor = false
        let token = epoch
        capturing = true
        SCScreenshotManager.captureImage(contentFilter:filter,configuration:config) { image,_ in
            let jpeg = image.flatMap { NSBitmapImageRep(cgImage:$0).representation(using:.jpeg,properties:[.compressionFactor:0.48]) }
            DispatchQueue.main.async {
                guard self.enabled, self.epoch == token else { return }
                self.capturing = false
                guard let jpeg, jpeg.count <= 500_000 else { self.stop(); self.changed?("Yakalama durdu · Yeniden seç…"); return }
                let hash = SHA256.hash(data:jpeg)
                if hash == self.last && self.skipped < 1 && self.pending == nil { self.skipped += 1; return }
                self.skipped = 0; self.last = hash
                let id = UUID().uuidString.lowercased()
                self.pending = id
                self.changed?("Eşlik açık · Yorum bekleniyor · Kapat")
                self.output?(id,jpeg.base64EncodedString())
            }
        }
    }
    func accepts(_ id:String) -> Bool {
        guard enabled, pending == id else { return false }
        pending = nil
        changed?("Eşlik açık · Pencere yorumlandı · Kapat")
        return true
    }
}
