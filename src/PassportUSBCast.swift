import Darwin
import Foundation
import IOKit

@MainActor
final class PassportUSBCast {
    private enum Mode: Int { case monochrome, color, fastColor, pipelined }

    private var fd: Int32 = -1
    private var connectionID: UInt64 = 0
    private var timer: Timer?
    private var reader: DispatchSourceRead?
    private var writer: DispatchSourceWrite?
    private var frame: (() -> Data?)?
    private var colorFrame: (() -> Data?)?
    private var mode: Mode?
    private var packet = [UInt8](repeating: 0, count: Int(TOUCHBAR_CAST_WIRE_MAX))
    private var packetLength = 0
    private var offset = 0
    private var line = [UInt8]()
    private var lastReply: TimeInterval?
    private var nextHello: TimeInterval = 0
    private var nextFrame: TimeInterval = 0
    private var nextColorHello: TimeInterval = 0
    private var nextFastProbe: TimeInterval = 0
    private var helloCount = 0
    private var live = false
    private var colorPayload = [UInt8](repeating: 0, count: Int(TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES))
    private var colorCurrent: Data?
    private var colorPrevious: Data?
    private var colorRow = 0
    private var colorChanged = false
    private var presentedFrames = [TimeInterval]()
    private var sequence: UInt16 = 0
    private var pendingBands = [(sequence: UInt16, enqueued: TimeInterval, bytes: Int)]()

    var isActive: Bool { fd >= 0 }
    private var linkStatus: String?
    var status: String? {
        guard mode == .pipelined, live, let linkStatus else { return linkStatus }
        let now = ProcessInfo.processInfo.systemUptime
        let count = presentedFrames.filter { now - $0 <= 2 }.count
        return linkStatus + (count == 0 ? " · 画面静止" : String(format: " · 更新 %.1f fps", Double(count) / 2))
    }

    static func ports() -> [String] {
        guard let matching = IOServiceMatching("IOSerialBSDClient") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        let options = UInt32(kIORegistryIterateRecursively | kIORegistryIterateParents)
        var paths = [String]()
        while true {
            let device = IOIteratorNext(iterator)
            if device == 0 { break }
            defer { IOObjectRelease(device) }
            let vendor = IORegistryEntrySearchCFProperty(device, kIOServicePlane, "idVendor" as CFString,
                                                         kCFAllocatorDefault, options) as? NSNumber
            let product = IORegistryEntrySearchCFProperty(device, kIOServicePlane, "idProduct" as CFString,
                                                          kCFAllocatorDefault, options) as? NSNumber
            guard vendor?.intValue == 0x303a, product?.intValue == 0x1001,
                  let path = IORegistryEntryCreateCFProperty(device, "IOCalloutDevice" as CFString,
                                                              kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                  path.hasPrefix("/dev/cu.usbmodem") else { continue }
            paths.append(path)
        }
        return paths.sorted()
    }

    func start(port: String, colorFrame: (() -> Data?)? = nil, frame: @escaping () -> Data?) {
        stop()
        let serial = open(port, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard serial >= 0 else {
            linkStatus = "无法打开 USB 串口 · " + String(cString: strerror(errno))
            return
        }

        var settings = termios()
        guard ioctl(serial, TIOCEXCL) == 0, tcgetattr(serial, &settings) == 0 else {
            linkStatus = "无法读取 USB 串口设置 · " + String(cString: strerror(errno))
            close(serial)
            return
        }
        cfmakeraw(&settings)
        settings.c_cflag |= tcflag_t(CLOCAL | CREAD)
        settings.c_cflag &= ~tcflag_t(HUPCL)
        guard cfsetspeed(&settings, speed_t(B115200)) == 0,
              tcsetattr(serial, TCSANOW, &settings) == 0 else {
            linkStatus = "无法配置 USB 串口 · " + String(cString: strerror(errno))
            close(serial)
            return
        }
        fd = serial
        self.frame = frame
        self.colorFrame = colorFrame
        linkStatus = "等待 Passport 打开 TOUCH BAR"
        let connection = connectionID
        let reader = DispatchSource.makeReadSource(fileDescriptor: serial, queue: .main)
        reader.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if self?.connectionID == connection { self?.pump() } }
        }
        reader.resume()
        self.reader = reader
        let timer = Timer(timeInterval: 1.0 / 240, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pump() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pump()
    }

    func stop() {
        connectionID &+= 1
        timer?.invalidate()
        timer = nil
        reader?.cancel()
        reader = nil
        writer?.cancel()
        writer = nil
        if fd >= 0 { close(fd) }
        fd = -1
        frame = nil
        colorFrame = nil
        line.removeAll(keepingCapacity: true)
        resetLink()
        linkStatus = nil
    }

    private func resetLink() {
        mode = nil
        packetLength = 0
        offset = 0
        lastReply = nil
        nextHello = 0
        nextFrame = 0
        nextColorHello = 0
        nextFastProbe = 0
        helloCount = 0
        live = false
        resetColorFrame()
    }

    private func resetColorFrame() {
        colorCurrent = nil
        colorPrevious = nil
        colorRow = 0
        colorChanged = false
        presentedFrames.removeAll(keepingCapacity: true)
        pendingBands.removeAll(keepingCapacity: true)
    }

    private func pump() {
        let now = ProcessInfo.processInfo.systemUptime
        readReplies(now: now)
        guard isActive else { return }

        let missingBand = pendingBands.first.map { now - $0.enqueued > 0.6 } ?? false
        if lastReply.map({ now - $0 > 2 }) == true || missingBand {
            resetLink()
            linkStatus = "等待 Passport 打开 TOUCH BAR"
        }
        for _ in 0..<Int(TOUCHBAR_CAST_PIPE_WINDOW) {
            if offset == packetLength {
                offset = 0
                packetLength = 0
                preparePacket(now: now)
            }
            guard offset < packetLength else {
                writer?.cancel()
                writer = nil
                return
            }
            let sent = packet.withUnsafeBytes { data in
                write(fd, data.baseAddress?.advanced(by: offset), packetLength - offset)
            }
            if sent > 0 { offset += sent }
            if offset == packetLength { continue }
            if sent < 0 && errno != EAGAIN && errno != EINTR { disconnect(); return }
            watchForWritablePort()
            return
        }
    }

    private func watchForWritablePort() {
        guard writer == nil else { return }
        let connection = connectionID
        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if self?.connectionID == connection { self?.pump() } }
        }
        writer = source
        source.resume()
    }

    private func preparePacket(now: TimeInterval) {
        switch mode {
        case .none:
            guard now >= nextHello else { return }
            let probes = [TOUCHBAR_CAST_HELLO_PIPE, TOUCHBAR_CAST_HELLO_FAST, TOUCHBAR_CAST_HELLO_COLOR, TOUCHBAR_CAST_HELLO]
            enqueue(colorFrame == nil ? TOUCHBAR_CAST_HELLO : probes[helloCount % probes.count])
            helloCount += 1
            nextHello = now + 0.5

        case .monochrome:
            if colorFrame != nil, now >= nextColorHello {
                enqueue(TOUCHBAR_CAST_HELLO_COLOR)
                nextColorHello = now + 2
            } else if now >= nextFrame, let frame = frame?(), frame.count == Int(TOUCHBAR_CAST_FRAME_BYTES) {
                frame.withUnsafeBytes { enqueue(TOUCHBAR_CAST_FRAME, $0.bindMemory(to: UInt8.self).baseAddress) }
                nextFrame = now + 0.10
            }

        case .color, .fastColor, .pipelined:
            let window = mode == .pipelined ? Int(TOUCHBAR_CAST_PIPE_WINDOW) : 1
            guard pendingBands.count < window else { return }
            if mode == .color, now >= nextFastProbe {
                enqueue(TOUCHBAR_CAST_HELLO_FAST)
                nextFastProbe = now + 2
            } else if queueColorBand(now: now) {
                return
            } else if pendingBands.isEmpty, now >= nextColorHello {
                enqueue(mode == .pipelined ? TOUCHBAR_CAST_HELLO_PIPE : mode == .fastColor
                        ? TOUCHBAR_CAST_HELLO_FAST : TOUCHBAR_CAST_HELLO_COLOR)
                nextColorHello = now + 0.65
            }
        }
    }

    private func enqueue(_ kind: touchbar_cast_kind_t, _ payload: UnsafePointer<UInt8>? = nil) {
        packetLength = touchbar_cast_encode(kind, payload, &packet, packet.count)
        offset = 0
    }

    private func queueColorBand(now: TimeInterval) -> Bool {
        let pipelined = mode == .pipelined
        let fast = pipelined || mode == .fastColor
        if colorCurrent == nil {
            guard now >= nextFrame, let frame = colorFrame?(),
                  frame.count == Int(TOUCHBAR_CAST_COLOR_FRAME_BYTES) else { return false }
            colorCurrent = frame
            colorRow = 0
            colorChanged = false
            let period = pipelined ? 1.0 / 30 : fast ? 0.04 : 0.08
            // Keep the 30 Hz phase despite timer jitter. After a missed period,
            // resume from the newest frame and avoid a burst of late frames.
            nextFrame = nextFrame > 0 && now - nextFrame < period ? nextFrame + period : now + period
        }
        guard let image = colorCurrent else { return false }
        let stride = Int(TOUCHBAR_CAST_COLOR_STRIDE)
        let height = Int(TOUCHBAR_CAST_COLOR_HEIGHT)
        let step = fast ? 1 : Int(TOUCHBAR_CAST_COLOR_ROWS)

        while colorRow < height {
            let row = colorRow
            let firstByte = row * stride
            let sentRows = image.withUnsafeBytes { pixels -> Int in
                let pixels = pixels.bindMemory(to: UInt8.self).baseAddress!.advanced(by: firstByte)
                if pipelined {
                    return colorPrevious?.withUnsafeBytes { previous in
                        let before = previous.bindMemory(to: UInt8.self).baseAddress!.advanced(by: firstByte)
                        return encodeRegion(row: row, pixels: pixels, previous: before)
                    } ?? encodeRegion(row: row, pixels: pixels, previous: nil)
                }
                if let previous = colorPrevious, previous.withUnsafeBytes({
                    memcmp(pixels, $0.baseAddress!.advanced(by: firstByte), step * stride) == 0
                }) { return 0 }
                if fast { return encodePackedBand(row: row, pixels: pixels) }

                let meta = Int(TOUCHBAR_CAST_COLOR_BAND_META)
                colorPayload[0] = UInt8(truncatingIfNeeded: sequence)
                colorPayload[1] = UInt8(sequence >> 8)
                colorPayload[2] = UInt8(truncatingIfNeeded: row)
                colorPayload[3] = UInt8(row >> 8)
                _ = colorPayload.withUnsafeMutableBytes {
                    memcpy($0.baseAddress!.advanced(by: meta), pixels, step * stride)
                }
                packetLength = touchbar_cast_encode(TOUCHBAR_CAST_COLOR_BAND, colorPayload, &packet, packet.count)
                return packetLength == 0 ? 0 : step
            }
            if sentRows > 0, pipelined {
                let outstanding = pendingBands.reduce(0) { $0 + $1.bytes }
                if packetLength + outstanding > Int(TOUCHBAR_CAST_PIPE_WINDOW_BYTES) {
                    // Wait for a DMA acknowledgement to return byte credit.
                    packetLength = 0
                    return false
                }
            }
            colorRow += max(step, abs(sentRows))
            if sentRows > 0 {
                offset = 0
                colorChanged = true
                pendingBands.append((sequence, now, packetLength))
                sequence &+= 1
                return true
            }
        }
        // A lost packet must not become the baseline for future deltas.
        guard pendingBands.isEmpty else { return false }
        if pipelined && colorChanged {
            presentedFrames.removeAll { now - $0 > 2 }
            presentedFrames.append(now)
        }
        colorPrevious = image
        colorCurrent = nil
        return false
    }

    private func encodeRegion(row: Int, pixels: UnsafePointer<UInt8>, previous: UnsafePointer<UInt8>?) -> Int {
        let remaining = Int(TOUCHBAR_CAST_COLOR_HEIGHT) - row
        let stride = Int(TOUCHBAR_CAST_COLOR_STRIDE)
        var rows = min(Int(TOUCHBAR_CAST_PACKED_ROWS), remaining)
        if let previous {
            // Anchor each rectangle to its first changed row, so a small
            // control crossing a fixed band boundary still fits one packet.
            var skip = 0
            while skip < remaining && memcmp(pixels + skip * stride, previous + skip * stride, stride) == 0 {
                skip += 1
            }
            if skip > 0 { return -skip }
            while rows > 1 && memcmp(pixels + (rows - 1) * stride, previous + (rows - 1) * stride, stride) == 0 {
                rows -= 1
            }
        }
        while rows > 0 {
            var column: UInt8 = 0
            var columns = UInt8(TOUCHBAR_CAST_COLOR_WIDTH)
            if let previous, !touchbar_cast_dirty_span(pixels, previous, UInt8(rows), &column, &columns) {
                return -rows
            }
            packetLength = touchbar_cast_encode_region(sequence, UInt16(row), UInt8(rows), column, columns,
                                                       pixels, &packet, packet.count)
            if packetLength > 0 { return rows }
            rows = rows > 3 ? max(3, rows / 2) : rows - 1
        }
        return 0
    }

    private func encodePackedBand(row: Int, pixels: UnsafePointer<UInt8>) -> Int {
        var rows = min(Int(TOUCHBAR_CAST_PACKED_ROWS), Int(TOUCHBAR_CAST_COLOR_HEIGHT) - row)
        while rows > 0 {
            packetLength = touchbar_cast_encode_packed(sequence, UInt16(row), UInt8(rows),
                                                       pixels, &packet, packet.count)
            if packetLength > 0 { return rows }
            // Even three completely different rows fit using literal runs.
            rows = rows > 3 ? max(3, rows / 2) : rows - 1
        }
        return 0
    }

    private func readReplies(now: TimeInterval) {
        var bytes = [UInt8](repeating: 0, count: 512)
        for _ in 0..<8 {
            let count = read(fd, &bytes, bytes.count)
            if count <= 0 {
                if count == 0 || (errno != EAGAIN && errno != EINTR) { disconnect() }
                return
            }
            for byte in bytes.prefix(count) {
                if byte == 10 {
                    let reply = String(decoding: line, as: UTF8.self)
                    acceptReply(reply, now: now)
                    line.removeAll(keepingCapacity: true)
                } else if byte != 13 && line.count < 200 {
                    line.append(byte)
                }
            }
        }
    }

    private func acceptReply(_ reply: String, now: TimeInterval) {
        let readyMode: Mode? = reply == TOUCHBAR_CAST_READY_PIPE ? .pipelined : reply == TOUCHBAR_CAST_READY_FAST
            ? .fastColor : reply == TOUCHBAR_CAST_READY_COLOR ? .color : nil
        if let readyMode, colorFrame != nil, readyMode.rawValue >= (mode?.rawValue ?? 0) {
            if mode != readyMode {
                mode = readyMode
                resetColorFrame()
                nextFrame = 0
                nextFastProbe = now + 0.65
                live = false
            }
            nextColorHello = now + 0.65
            lastReply = now
            if !live { linkStatus = "已连接 · 等待全彩画面" }
        } else if reply == TOUCHBAR_CAST_READY, mode == nil || mode == .monochrome {
            mode = .monochrome
            lastReply = now
            if !live { linkStatus = "已连接 · 等待 Touch Bar 画面" }
        } else if reply == TOUCHBAR_CAST_LIVE, mode == .monochrome {
            lastReply = now
            live = true
            linkStatus = "正在投送 Touch Bar · 兼容模式"
        } else if let pending = pendingBands.first, reply == TOUCHBAR_CAST_BAND_ACK + String(pending.sequence) {
            pendingBands.removeFirst()
            lastReply = now
            nextColorHello = now + 0.65
            live = true
            linkStatus = mode == .pipelined || mode == .fastColor
                ? "正在全屏原色投送 · 高速 USB" : "正在全屏原色投送 · USB"
        }
    }

    private func disconnect() {
        stop()
        linkStatus = "USB 投送已断开"
    }
}
