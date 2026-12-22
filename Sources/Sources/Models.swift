import Foundation
import UIKit
import AVFoundation

struct Song: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    var fileName: String
    var dateAdded: Date
    var duration: TimeInterval
    var waveform: [Float]
    var lowEndScore: Float
    var artworkData: Data?

    var customFXEnabled: Bool = false
    var savedSpeed: Float = 1.0
    var savedReverb: Float = 0.0
    var savedPreamp: Float = -8.0
    var savedBands: [Float] = [7.0, 4.5, 1.5, -2.5, -1.0, 0.5, 2.0, 2.5, 2.0, 1.5]

    var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    var artworkImage: UIImage? {
        guard let data = artworkData else { return nil }
        return UIImage(data: data)
    }
}

enum SortOption: String, CaseIterable {
    case newest = "Newest"
    case oldest = "Oldest"
    case title = "A–Z"
    case artist = "Artist"
}

enum MetadataExtractor {
    static func extract(from url: URL) async -> (title: String, artist: String, album: String, duration: TimeInterval, artwork: Data?, waveform: [Float], lowEndScore: Float) {
        let asset = AVURLAsset(url: url)
        var title = url.deletingPathExtension().lastPathComponent
        var artist = "Unknown Artist"
        var album = "Single"
        var artworkData: Data? = nil

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { title = val }
                case .commonKeyArtist:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { artist = val }
                case .commonKeyAlbumName:
                    if let val = try? await item.load(.stringValue), !val.isEmpty { album = val }
                case .commonKeyArtwork:
                    if let data = try? await item.load(.dataValue) { artworkData = data }
                default: break
                }
            }
        }

        let durationTime = (try? await asset.load(.duration)) ?? .zero
        let duration = CMTimeGetSeconds(durationTime).isFinite ? CMTimeGetSeconds(durationTime) : 0
        let analysis = analyzeAudio(asset: asset)
        return (title, artist, album, duration, artworkData, analysis.peaks, analysis.lowEndScore)
    }

    private static func analyzeAudio(asset: AVAsset) -> (peaks: [Float], lowEndScore: Float) {
        let targetBars = 65
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return (Array(repeating: 0.35, count: targetBars), 0.35)
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        reader.startReading()

        var allSamples: [Float] = []
        var lowPassState: Float = 0
        var lowEnergySum: Float = 0
        var totalEnergySum: Float = 0
        let alpha: Float = 0.015

        while let buffer = output.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            data.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            let count = length / 2
            data.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                for i in stride(from: 0, to: count, by: 8) {
                    let norm = abs(Float(samples[i]) / 32768.0)
                    allSamples.append(norm)
                    lowPassState = lowPassState + alpha * (norm - lowPassState)
                    lowEnergySum += lowPassState * lowPassState
                    totalEnergySum += norm * norm
                }
            }
        }

        guard !allSamples.isEmpty else {
            return (Array(repeating: 0.35, count: targetBars), 0.35)
        }

        let chunkSize = max(1, allSamples.count / targetBars)
        var peaks: [Float] = []
        for i in 0..<targetBars {
            let start = i * chunkSize
            let end = min(allSamples.count, start + chunkSize)
            if start < end {
                let maxVal = allSamples[start..<end].max() ?? 0.2
                peaks.append(min(1.0, max(0.15, maxVal * 1.25)))
            } else {
                peaks.append(0.2)
            }
        }

        let ratio = totalEnergySum > 0 ? (lowEnergySum / totalEnergySum) : 0.3
        let lowEndScore = min(1.0, max(0.0, (ratio - 0.12) * 3.2))
        return (peaks, lowEndScore)
    }
}
