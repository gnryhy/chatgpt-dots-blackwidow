import Foundation

struct BridgeUpdate: Decodable {
    struct Message: Decodable {
        let id: String
        let body: String
        let status: String
        let created, answered_at, typing_until: Double?
        let answer: String?
        var side:Int? = nil
        var media:String? = nil
        var extraMedia:String? = nil
        var mediaTypes:[String] { [media].compactMap { $0 } + (extraMedia?.components(separatedBy:",") ?? []) }
        var key:String { id + (side == 1 ? "/reply" : "/me") }
        var stamp:Double { side == 1 ? answered_at ?? (created ?? 0)+0.001 : created ?? 0 }
    }
    struct SampleScore: Decodable {
        let sample_id, activity, tone: String
        let activity_score, tone_score: Double
    }
    struct TracePoint:Decodable {let id,event:String;let time:Double}
    let screenTrace:TracePoint?
    let sampleScore: SampleScore?
    let sampleFailure, sampleStage, sampleProgress: String?
    let history: [Message]?
    let page:[Message]?
    let hasMore, resetHistory:Bool?
    let days,preview:Int?
    let request, exportID,fileData:String?
    let online: Bool?
    let instruction, connectionError: String?
    let paired: Bool?
    let message: Message?
    let accepted: String?
    let rejected: String?
    let error: String?
}

final class BubbleBridge {
    let process = Process()
    let commands = Pipe()
    let events = Pipe()
    var receive: ((BridgeUpdate) -> Void)?
    var stopped: (() -> Void)?

    func start() throws {
        let script = Bundle.main.resourceURL!.appendingPathComponent("bridge.py")
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", script.path, CommandLine.arguments.contains("--test-transport") ? "ui" : "native"]
        process.standardInput = commands
        process.standardOutput = events
        process.standardError = FileHandle.nullDevice
        try process.run()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var buffer = Data()
            while true {
                let next = self.events.fileHandleForReading.availableData
                if next.isEmpty { break }
                buffer.append(next)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    guard let update = try? JSONDecoder().decode(BridgeUpdate.self, from: line) else { continue }
                    DispatchQueue.main.async { self.receive?(update) }
                }
            }
            DispatchQueue.main.async { self.stopped?() }
        }
    }

    func sendFiles(_ files:[[String:String]],text:String,id:String) throws {
        var line = try JSONSerialization.data(withJSONObject:["files":files,"text":text,"id":id])
        line.append(10)
        try commands.fileHandleForWriting.write(contentsOf:line)
    }
    func send(_ text: String, id: String) throws {
        var data = try JSONEncoder().encode(["id": id, "text": text])
        data.append(10)
        try commands.fileHandleForWriting.write(contentsOf: data)
    }

    func requestPairingText() throws {
        try commands.fileHandleForWriting.write(contentsOf: Data("{\"action\":\"pair\"}\n".utf8))
    }
    func screen(_ fields:[String:String]) throws {
        var line = try JSONEncoder().encode(fields)
        line.append(10)
        try commands.fileHandleForWriting.write(contentsOf:line)
    }
    func finish() {
        try? commands.fileHandleForWriting.close()
    }
}
