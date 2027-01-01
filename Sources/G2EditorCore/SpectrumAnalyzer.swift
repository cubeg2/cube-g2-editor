// SpectrumAnalyzer.swift
// One slice of the Spectrum window: Fourier transform of a piece of sound, read at points spaced logarithmically, the
// way the ear hears and MOTU CueMix draws. The plan and the places of the points are worked out once per sample rate.
// → [[Docs/ui/spectrogram]]

import Accelerate
import Foundation

struct SpectrumAnalyzer {
    /// Where one point of the axis reads the transform.
    private enum Place {
        /// Several lines of the transform fall on the point: the loudest counts, or a thin peak would flicker.
        case loudest(ClosedRange<Int>)
        /// The point lies between two lines (bass): straight between them.
        case between(Int, Float)
        case silent
    }

    let size: Int
    let rate: Double
    private let window: [Float]
    private let scale: Float
    private let places: [Place]
    private let transform: vDSP.DiscreteFourierTransform<Float>

    init?(size: Int, rate: Double) {
        guard size > 1, rate > 0,
              let transform = try? vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward,
                                                                 transformType: .complexComplex, ofType: Float.self)
        else { return nil }
        self.size = size
        self.rate = rate
        self.transform = transform
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        scale = 2 / max(vDSP.sum(window), 1)
        places = Self.places(size: size, rate: rate)
    }

    private static func places(size: Int, rate: Double) -> [Place] {
        let lines = size / 2
        let lineWidth = rate / Double(size)
        let count = LiveSpectrogram.bins
        let ratio = LiveSpectrogram.topHz / LiveSpectrogram.bottomHz
        let halfStep = pow(ratio, 0.5 / Double(count - 1))
        return (0 ..< count).map { point in
            let hz = LiveSpectrogram.bottomHz * pow(ratio, Double(point) / Double(count - 1))
            guard hz < rate / 2 else { return .silent }
            let first = Int((hz / halfStep / lineWidth).rounded(.up))
            let last = Int((hz * halfStep / lineWidth).rounded(.down))
            if last > first, first >= 1, last < lines { return .loudest(first ... last) }
            let place = hz / lineWidth
            let low = Int(place)
            guard low + 1 < lines else { return .silent }
            return .between(low, Float(place - Double(low)))
        }
    }

    /// Decibels, one per point of the axis: −`floorDB`…0.
    func decibels(from samples: [Float]) -> [Double] {
        let (real, imaginary) = transform.transform(real: vDSP.multiply(samples, window),
                                                    imaginary: [Float](repeating: 0, count: size))
        let lines = size / 2
        // Decibels before reading between two lines: a tone then keeps a round top instead of a jagged one.
        var decibels = [Float](repeating: 0, count: lines)
        for line in 0 ..< lines {
            decibels[line] = real[line] * real[line] + imaginary[line] * imaginary[line]
        }
        decibels = vForce.log10(vDSP.add(1e-20, vDSP.multiply(scale * scale, decibels)))
        let floor = Float(LiveSpectrogram.floorDB)
        return places.map { place in
            let level: Float = switch place {
            case .silent: -.infinity
            case let .loudest(range): 10 * (decibels[range].max() ?? -.infinity)
            case let .between(low, fraction): 10 * (decibels[low] * (1 - fraction) + decibels[low + 1] * fraction)
            }
            return Double(max(-floor, min(0, level)))
        }
    }
}
