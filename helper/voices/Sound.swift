import AVFoundation
import FluidAudio

/// One side of a recording at 16 kHz. It is read from a file that has no name any more, not held in memory: two
/// hours take half a gigabyte.
struct Sound: AudioSampleSource {
    private let data: Data
    var sampleCount: Int { data.count / 4 }

    func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int) {
        let count = min(count, sampleCount - offset)
        guard offset >= 0, count > 0 else { return }
        data.withUnsafeBytes { destination.update(from: $0.bindMemory(to: Float.self).baseAddress! + offset, count: count) }
    }

    func samples(_ range: Range<Int>) -> [Float] {
        let range = range.clamped(to: 0..<sampleCount)
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)[range]) }
    }

    /// Reads both sides of a recording. The left is nil when it is no different from the right: a room, or a
    /// recording with one channel.
    static func sides(of url: URL) throws -> (left: Sound?, right: Sound) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            note(error)
            throw problem("The recording could not be read.")
        }
        let format = file.processingFormat, stereo = format.channelCount > 1
        guard let left = Resampler(sourceRate: format.sampleRate), let right = Resampler(sourceRate: format.sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { throw problem("Unsupported audio file.") }
        let files = [try Scratch(), try Scratch()]
        var all = 0.0, apart = 0.0
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            let side = { (index: Int) in Array(UnsafeBufferPointer(start: buffer.floatChannelData![index], count: Int(buffer.frameLength))) }
            let last = right.convert(side(stereo ? 1 : 0))
            try files[1].write(last)
            guard stereo else { continue }
            let first = left.convert(side(0))
            try files[0].write(first)
            for (one, other) in zip(first, last) {
                all += Double(one * one)
                apart += Double((one - other) * (one - other))
            }
        }
        // Compression leaves a little difference between two channels that were the same.
        return (stereo && apart > all * 0.01 ? try files[0].sound() : nil, try files[1].sound())
    }

    private struct Scratch {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minutes-voices.\(UUID().uuidString)")
        let handle: FileHandle

        init() throws {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            handle = try FileHandle(forUpdating: url)
            // Gone from the disk as soon as this process is, however that ends.
            try FileManager.default.removeItem(at: url)
        }

        func write(_ samples: [Float]) throws { try samples.withUnsafeBytes { try handle.write(contentsOf: $0) } }

        func sound() throws -> Sound {
            let size = Int(try handle.offset())
            guard size > 0 else { return Sound(data: Data()) }
            guard let start = mmap(nil, size, PROT_READ, MAP_PRIVATE, handle.fileDescriptor, 0), start != MAP_FAILED else {
                throw problem("There is not enough memory to read the recording.")
            }
            return Sound(data: Data(bytesNoCopy: start, count: size, deallocator: .unmap))
        }
    }
}
