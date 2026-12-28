import Accelerate
import Foundation

/// Mạng nơ-ron nhỏ (73 nghìn tham số) phân biệt nét viết tay với nét in, chạy hoàn toàn trên máy.
///
/// Đầu vào là vùng quanh một điểm mực ở hai cỡ: 32×32 điểm sát nét, và 96×96 điểm thu nhỏ ba lần để
/// thấy các chữ bên cạnh. Trọng số nằm trong `Handwriting.bin`, học từ các trang do máy sinh ra.
final class HandwritingNetwork {
    static let shared = Bundle.main.url(forResource: "Handwriting", withExtension: "bin")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap(HandwritingNetwork.init(data:))

    static let side = 32
    private static let hidden = 48

    /// Lớp tích chập bước 2; dữ liệu xếp theo hàng, cột, rồi kênh.
    private struct Convolution {
        let kernel: Int, inputs: Int, outputs: Int, inputSide: Int
        var weights: [Float] = []
        var biases: [Float] = []

        var outputSide: Int { inputSide / 2 }
        var window: Int { kernel * kernel * inputs }
    }

    private let layers: [Convolution]
    private let hiddenWeights: [Float]
    private let hiddenBiases: [Float]
    private let finalWeights: [Float]
    private let finalBias: Float
    /// Điểm mà bản huấn luyện tính ra cho mẫu thử cố định; kiểm thử dùng để đối chiếu.
    let expectedCheck: Float

    init?(data: Data) {
        guard data.count % 4 == 0 else { return nil }
        let values = data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 4).map {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: UInt32.self)))
            }
        }
        var layers = [
            Convolution(kernel: 5, inputs: 2, outputs: 16, inputSide: 32),
            Convolution(kernel: 3, inputs: 16, outputs: 32, inputSide: 16),
            Convolution(kernel: 3, inputs: 32, outputs: 64, inputSide: 8),
        ]
        let flat = 4 * 4 * 64
        var expected = flat * Self.hidden + Self.hidden * 2 + 2
        for layer in layers { expected += (layer.window + 1) * layer.outputs }
        guard values.count == expected else { return nil }

        var next = 0
        func take(_ count: Int) -> [Float] {
            defer { next += count }
            return Array(values[next..<next + count])
        }
        for index in layers.indices {
            layers[index].weights = take(layers[index].window * layers[index].outputs)
            layers[index].biases = take(layers[index].outputs)
        }
        self.layers = layers
        hiddenWeights = take(flat * Self.hidden)
        hiddenBiases = take(Self.hidden)
        finalWeights = take(Self.hidden)
        finalBias = take(1)[0]
        expectedCheck = take(1)[0]
    }

    /// Vùng nhớ tạm cho một luồng, dùng lại giữa các lần chấm.
    final class Workspace {
        /// 32×32×2 giá trị 0...1 (0 là giấy trắng): sát nét, rồi tới cỡ thu nhỏ, xen kẽ theo điểm.
        var input = [Float](repeating: 0, count: HandwritingNetwork.side * HandwritingNetwork.side * 2)
        fileprivate var windows: [[Float]]
        fileprivate var outputs: [[Float]]
        fileprivate var hidden = [Float](repeating: 0, count: HandwritingNetwork.hidden)

        init(_ network: HandwritingNetwork) {
            windows = network.layers.map {
                [Float](repeating: 0, count: $0.outputSide * $0.outputSide * $0.window)
            }
            outputs = network.layers.map {
                [Float](repeating: 0, count: $0.outputSide * $0.outputSide * $0.outputs)
            }
        }
    }

    /// Dương là viết tay, âm là chữ in; càng xa 0 càng chắc chắn.
    func score(_ space: Workspace) -> Float {
        var values = space.input
        for (index, layer) in layers.enumerated() {
            gather(values, layer, into: &space.windows[index])
            vDSP_mmul(
                space.windows[index], 1, layer.weights, 1, &space.outputs[index], 1,
                vDSP_Length(layer.outputSide * layer.outputSide),
                vDSP_Length(layer.outputs),
                vDSP_Length(layer.window)
            )
            activate(&space.outputs[index], adding: layer.biases)
            values = space.outputs[index]
        }

        vDSP_mmul(
            values, 1, hiddenWeights, 1, &space.hidden, 1,
            1, vDSP_Length(Self.hidden), vDSP_Length(hiddenWeights.count / Self.hidden)
        )
        activate(&space.hidden, adding: hiddenBiases)
        var result: Float = 0
        vDSP_dotpr(space.hidden, 1, finalWeights, 1, &result, vDSP_Length(Self.hidden))
        return result + finalBias
    }

    /// Cộng độ lệch của từng kênh rồi bỏ phần âm.
    private func activate(_ values: inout [Float], adding biases: [Float]) {
        let channels = biases.count
        values.withUnsafeMutableBufferPointer { values in
            biases.withUnsafeBufferPointer { biases in
                for start in stride(from: 0, to: values.count, by: channels) {
                    for channel in 0..<channels {
                        values[start + channel] = max(0, values[start + channel] + biases[channel])
                    }
                }
            }
        }
    }

    /// Trải cửa sổ quanh từng vị trí thành một hàng, ngoài rìa là 0.
    private func gather(_ values: [Float], _ layer: Convolution, into windows: inout [Float]) {
        let side = layer.inputSide, inputs = layer.inputs, kernel = layer.kernel, padding = kernel / 2
        values.withUnsafeBufferPointer { values in
            windows.withUnsafeMutableBufferPointer { windows in
                var target = 0
                for y in 0..<layer.outputSide {
                    for x in 0..<layer.outputSide {
                        for row in (y * 2 - padding)..<(y * 2 - padding + kernel) {
                            for column in (x * 2 - padding)..<(x * 2 - padding + kernel) {
                                if row < 0 || column < 0 || row >= side || column >= side {
                                    for _ in 0..<inputs {
                                        windows[target] = 0
                                        target += 1
                                    }
                                } else {
                                    let source = (row * side + column) * inputs
                                    for channel in 0..<inputs {
                                        windows[target] = values[source + channel]
                                        target += 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
