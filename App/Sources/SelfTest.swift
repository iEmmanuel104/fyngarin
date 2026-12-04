import CoreVideo
import Foundation
import FyngarinCore
import FyngarinVoice
import QuartzCore

/// `Fyngarin --selftest`: exercises the real runtime path (luma sampling, Core Image
/// enhancement, Vision hand pose, gesture engine) on synthetic frames — no camera
/// or permissions needed. Prints timings and exits non-zero on failure.
enum SelfTest {
    static func run() -> Int32 {
        let pipeline = TrackingPipeline()
        var failures: [String] = []

        func frame(luma: UInt8, width: Int = 1280, height: Int = 720) -> CVPixelBuffer? {
            var buffer: CVPixelBuffer?
            let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attrs, &buffer)
            guard let buffer else { return nil }
            CVPixelBufferLockBaseAddress(buffer, [])
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
                let size = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
                memset(base, plane == 0 ? Int32(luma) : 128, size)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return buffer
        }

        for (label, luma, expected) in [
            ("normal", UInt8(120), LightingState.normal), ("dark", UInt8(15), .dark), ("bright", UInt8(220), .bright),
        ] {
            guard let buffer = frame(luma: luma) else { failures.append("could not allocate frame"); continue }
            pipeline.analyzer.reset()
            var result: PipelineResult?
            var trackerTimes: [Double] = []
            for i in 0..<40 {
                result = pipeline.process(buffer, timestamp: CACurrentMediaTime() + Double(i) / 60, suppressed: false)
                trackerTimes.append(result!.trackerMilliseconds)
            }
            guard let r = result else { continue }
            let median = trackerTimes.sorted()[trackerTimes.count / 2]
            print(
                String(
                    format: "[%@] lighting=%@ enhanced=%@ hands=%d tracker(median)=%.2f ms pipeline=%.2f ms",
                    label, r.lighting.rawValue, r.enhanced ? "yes" : "no", r.hands.count, median, r.totalMilliseconds))
            if r.lighting != expected { failures.append("\(label): expected \(expected), got \(r.lighting)") }
            if expected == .dark && !r.enhanced { failures.append("dark frame was not enhanced") }
            if !r.hands.isEmpty { failures.append("\(label): phantom hands on a blank frame") }
        }

        print("Cameras visible: \(CameraManager.availableCameras().map { "\($0.name) [\($0.kind)]" })")
        print("Accessibility trusted: \(EventInjector.isTrusted)")
        if failures.isEmpty {
            print("SELFTEST PASS")
            return 0
        }
        failures.forEach { print("FAIL: \($0)") }
        return 1
    }

    /// `--voicetest`: speech file → on-device transcription → wake phrase → grammar, plus assistant availability.
    static func runVoice() -> Int32 {
        let semaphore = DispatchSemaphore(value: 0)
        var code: Int32 = 1
        Task.detached {
            let start = CACurrentMediaTime()
            let result = await VoiceController.selfTest()
            let seconds = CACurrentMediaTime() - start
            print("Speech available: \(SpeechListener.isAvailable)")
            if let error = result.error {
                print("FAIL: \(error)")
            } else {
                print(String(format: "Transcript: \"%@\" (%.1f s incl. synthesis)", result.transcript, seconds))
                print("Parsed: \(result.intent.map { "\($0.commands) — \($0.reply)" } ?? "nil")")
                code = result.intent?.commands == [.openApp("Safari")] ? 0 : 1
            }
            print("On-device assistant: \(Assistant.unavailableReason(for: .onDevice) ?? "available")")
            if Assistant.unavailableReason(for: .onDevice) == nil {
                // Free-form request the grammar can't parse; record tool calls instead of acting.
                let recorder = CommandLog()
                let assistant = Assistant(provider: .onDevice) { command in
                    await recorder.add(command)
                    return "Done: \(command.label)"
                }
                let request = "I need to jot something down, could you bring up the Notes app for me"
                let t0 = CACurrentMediaTime()
                do {
                    let reply = try await assistant.respond(to: request)
                    let calls = await recorder.commands
                    print(String(format: "Assistant (%.1f s): reply \"%@\", tool calls %@", CACurrentMediaTime() - t0, reply, "\(calls)"))
                    if !calls.contains(.openApp("Notes")) {
                        print("FAIL: assistant did not open Notes")
                        code = 1
                    }
                } catch {
                    print("FAIL: assistant error \(error.localizedDescription)")
                    code = 1
                }
            }
            if await !voiceStudioCheck() { code = 1 }
            print(code == 0 ? "VOICETEST PASS" : "VOICETEST FAIL")
            semaphore.signal()
        }
        semaphore.wait()
        return code
    }
}

extension SelfTest {
    /// VoiceStudio path: speech → file, file → transcript → wake phrase → grammar.
    /// Skips (passes) when VoiceStudio isn't running or still needs setup; fails on wrong results.
    static func voiceStudioCheck() async -> Bool {
        // A closed port must be detected fast so the router falls back without delay.
        let t = CACurrentMediaTime()
        let down = await VoiceStudioClient(baseURL: URL(string: "http://127.0.0.1:9")!).discover()
        print(String(format: "VoiceStudio fallback detection: %@ in %.2f s", down == nil ? "down" : "UP?!", CACurrentMediaTime() - t))
        if down != nil { return false }

        let client = VoiceStudioClient()
        guard let info = await client.discover() else {
            print("VoiceStudio: not running (skipped)")
            return true
        }
        print("VoiceStudio: \(info.protocolName) v\(info.version ?? "?")")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fyngarin-vs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let phrase = "Hey Jarvis, open Safari."
        var audio = dir.appendingPathComponent("say.wav")

        // Text to speech: time to first streamed audio, then a whole file to transcribe.
        do {
            let t0 = CACurrentMediaTime()
            var firstAudio: Double?
            var bytes = 0
            for try await chunk in client.speechStream(text: phrase, voice: nil) {
                if firstAudio == nil { firstAudio = CACurrentMediaTime() - t0 }
                bytes += chunk.count
            }
            let seconds = Double(bytes) / 2 / VoiceStudioClient.speechSampleRate
            let total = CACurrentMediaTime() - t0
            print(
                String(
                    format: "VoiceStudio TTS: first audio %.2f s, %.1f s of speech in %.2f s", firstAudio ?? -1, seconds, total))
            if bytes == 0 {
                print("FAIL: VoiceStudio returned no audio")
                return false
            }
            let wav = try await client.speech(text: phrase, voice: nil, format: "wav")
            audio = dir.appendingPathComponent("voicestudio.wav")
            try wav.write(to: audio)
        } catch let error as VoiceStudioError where error.needsSetupInVoiceStudio {
            print("VoiceStudio TTS: needs setup in VoiceStudio (skipped): \(error.localizedDescription)")
        } catch {
            print("FAIL: VoiceStudio TTS \(error.localizedDescription)")
            return false
        }
        if audio.lastPathComponent == "say.wav" {
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-o", audio.path, "--data-format=LEI16@16000", phrase]
            try? say.run()
            say.waitUntilExit()
        }

        // Speech to text on the produced audio.
        do {
            let t0 = CACurrentMediaTime()
            let transcript = try await client.transcribe(fileURL: audio, language: "en")
            let intent = VoiceGrammar.parse(WakePhrase.match(in: transcript) ?? transcript)
            let elapsed = CACurrentMediaTime() - t0
            print(
                String(
                    format: "VoiceStudio STT (%.2f s, %@): \"%@\" → %@", elapsed, audio.lastPathComponent, transcript,
                    "\(intent?.commands ?? [])"))
            if intent?.commands != [.openApp("Safari")] {
                print("FAIL: VoiceStudio transcript didn't parse to open Safari")
                return false
            }
        } catch let error as VoiceStudioError where error.needsSetupInVoiceStudio {
            print("VoiceStudio STT: needs setup in VoiceStudio (skipped): \(error.localizedDescription)")
        } catch {
            print("FAIL: VoiceStudio STT \(error.localizedDescription)")
            return false
        }
        return true
    }

    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    /// `--soak SECONDS`: runs the full pipeline (Vision on live-size frames, gestures, routing, command
    /// execution with event posting OFF, 120 Hz pointer ticks) and reports memory growth and timings.
    static func runSoak(seconds: Double) -> Int32 {
        let pipeline = TrackingPipeline()
        let executor = CommandExecutor()
        executor.injector.enabled = false
        executor.display = DisplayProfile.activeDisplays().first
        let router = CommandRouter(bindings: BindingPreset.media.bindingSet)
        let engine = GestureEngine()
        engine.handPreference = .any
        var config = GestureConfig()
        BindingPreset.media.bindingSet.apply(to: &config)
        engine.config = config

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &buffer)
        guard let buffer else { return 1 }

        let start = CACurrentMediaTime()
        // Warm up caches/allocators before the baseline.
        for i in 0..<60 { _ = pipeline.process(buffer, timestamp: start + Double(i) / 30, suppressed: false) }
        let baseline = residentMB()
        var frames = 0, commands = 0, maxMs = 0.0, totalMs = 0.0
        var samples: [Double] = []
        let t0 = CACurrentMediaTime()
        while CACurrentMediaTime() - t0 < seconds {
            let t = CACurrentMediaTime()
            let r = pipeline.process(buffer, timestamp: t, suppressed: false)
            totalMs += r.totalMilliseconds
            maxMs = max(maxMs, r.totalMilliseconds)
            // A scripted hand: hover, tap, drag, swipe, cycling every 4 s.
            let phase = (t - t0).truncatingRemainder(dividingBy: 4)
            let x = 0.3 + 0.4 * (phase / 4)
            let hand = SoakHands.hand(at: Point2(x, 0.5), pinched: (1.0..<1.3).contains(phase) || (2.0..<3.0).contains(phase))
            for event in engine.process(hands: [hand], timestamp: t).events {
                for command in router.commands(for: event, map: { $0 }) {
                    executor.execute(command, at: t)
                    commands += 1
                }
            }
            for k in 0..<4 { executor.pointer.tick(at: t + Double(k) / 120) }
            frames += 1
            if frames % 300 == 0 { samples.append(residentMB()) }
            let next = t0 + Double(frames) / 30
            let wait = next - CACurrentMediaTime()
            if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
        }
        let end = residentMB()
        print(
            String(
                format: "Soak %.0f s: %d frames, %d commands, pipeline avg %.2f ms / max %.2f ms", seconds, frames, commands,
                totalMs / Double(max(1, frames)), maxMs))
        print(
            String(
                format: "Memory: baseline %.1f MB → end %.1f MB (growth %.1f MB); samples %@", baseline, end, end - baseline,
                samples.map { String(format: "%.0f", $0) }.joined(separator: ",")))
        let pass = end - baseline < 20 && commands > 0
        print(pass ? "SOAK PASS" : "SOAK FAIL")
        return pass ? 0 : 1
    }
}

extension SelfTest {
    /// `--replay CLIP.mov`: prints the clip's gesture summary as JSON (used by scripts/replay-tests.sh).
    static func runReplay(path: String) -> Int32 {
        do {
            let summary = try VideoReplay.run(url: URL(fileURLWithPath: path))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(summary), as: UTF8.self))
            return 0
        } catch {
            FileHandle.standardError.write(Data("replay failed: \(error.localizedDescription)\n".utf8))
            return 2
        }
    }
}

/// Minimal synthetic hand for the soak run (pointing pose; pinched or open).
enum SoakHands {
    static func hand(at p: Point2, pinched: Bool) -> HandPose {
        let s = 0.15
        let pinch = Point2(-0.55, -0.35)
        let origin = p - pinch * s
        let r = pinched ? 0.1 : 0.8
        var local = [Point2](repeating: .zero, count: 21)
        func set(_ j: HandJoint, _ x: Double, _ y: Double) { local[j.rawValue] = Point2(x, y) }
        set(.wrist, 0, 1); set(.thumbCMC, -0.3, 0.8); set(.thumbMP, -0.45, 0.55); set(.thumbIP, -0.6, 0.15)
        set(.thumbTip, pinch.x - r / 2, pinch.y)
        set(.indexMCP, -0.25, 0.05); set(.indexPIP, -0.35, -0.2); set(.indexDIP, -0.4, -0.3); set(.indexTip, pinch.x + r / 2, pinch.y)
        set(.middleMCP, 0, 0); set(.middlePIP, 0, -0.35); set(.middleDIP, 0, -0.6); set(.middleTip, 0, -0.8)
        set(.ringMCP, 0.22, 0.05); set(.ringPIP, 0.22, -0.2); set(.ringDIP, 0.2, -0.05); set(.ringTip, 0.18, 0.1)
        set(.littleMCP, 0.42, 0.15); set(.littlePIP, 0.42, -0.05); set(.littleDIP, 0.4, 0.1); set(.littleTip, 0.38, 0.2)
        return HandPose(joints: local.map { JointSample(location: origin + $0 * s, confidence: 0.9) }, chirality: .right, aspect: 1)
    }
}

actor CommandLog {
    var commands: [Command] = []
    func add(_ c: Command) { commands.append(c) }
}
