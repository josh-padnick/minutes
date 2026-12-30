import CoreML
import CryptoKit
import FluidAudio
import Foundation

/// The models that tell voices apart: pyannote's community-1 pipeline, converted to Core ML by Fluid Inference
/// (CC-BY-4.0, see NOTICE.md beside them). They are fetched once, as plain files at a fixed revision, and used
/// only when every byte is as expected.
enum Models {
    private static let source = URL(
        string: "https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve/7eab74f3463c736418d0eb10296261ae581146c9/"
    )!
    private static let files: [(path: String, size: Int, sha256: String)] = [
        ("Embedding.mlmodelc/analytics/coremldata.bin", 243, "8d6706436639b53830b4dbe8aaf9c9a843f7f582d63e16f3cb8bb7c6ccd58682"),
        ("Embedding.mlmodelc/coremldata.bin", 704, "4a705bac27d151d9642f37609296042a15602a42253039e0921dc9e75da7e004"),
        ("Embedding.mlmodelc/metadata.json", 2_818, "1854371eb6b438fb8aeac96afb45c999af7902581c06afdfcd7ff3cb1ce66be5"),
        ("Embedding.mlmodelc/model.mil", 78_432, "22fa958aef72a561c21f874a07cbdcd30fdf40ee961c0bc2fb67c119273b46d3"),
        ("Embedding.mlmodelc/weights/weight.bin", 13_412_288, "99356b2985b8d43880a657024d941d450b38820451ccff903f76ed4e52d1868b"),
        ("FBank.mlmodelc/analytics/coremldata.bin", 243, "0e8bd3a8b82ac123580989f490e4d9245127c535857630b543311268accc3f0a"),
        ("FBank.mlmodelc/coremldata.bin", 853, "57ac436bb0671cbb5527a339134d695f752eb77f7a18966b93c6835335595759"),
        ("FBank.mlmodelc/metadata.json", 3_409, "2623785f5d186893b82d01e84aa33a7704ef763c3309e02055f22dc9d871ce9a"),
        ("FBank.mlmodelc/model.mil", 15_667, "27aaeb21569e81bdbe2eef87789f50a37cfea800039bd134448a9417de2f30ed"),
        ("FBank.mlmodelc/weights/weight.bin", 1_776_896, "9e83fdd3ea78064b078069e4d9141603c61c47a27fd19e7e3142ff7476f8db36"),
        ("PldaRho.mlmodelc/analytics/coremldata.bin", 243, "8940ea6044dbcbefa22da8cc41e0b485e1fb5ed89aecaf37c6e0c483a97ddcd7"),
        ("PldaRho.mlmodelc/coremldata.bin", 763, "4d9741477f721c79b09fcdfe455110c4b7d4272e2de3496bf1729d966d3ee418"),
        ("PldaRho.mlmodelc/metadata.json", 2_749, "b314cf25a93e46b4076883a6f5a2f8848b73c3851bd9d36074d067f35a1c7945"),
        ("PldaRho.mlmodelc/model.mil", 7_613, "83aee2e5310d19b5f202aea97d07a0e12102556d1b32ef3ed08b36f7f9725041"),
        ("PldaRho.mlmodelc/weights/weight.bin", 200_192, "80f7d229202636d372428c90596f11a91545f07da77259f07153aaf225914a36"),
        ("Segmentation.mlmodelc/analytics/coremldata.bin", 243, "64265f8e7ad41a5f68d630c15288c2499cca5892ad49e20096819cdeac004cdb"),
        ("Segmentation.mlmodelc/coremldata.bin", 812, "ea51481b8bd3e496ad3cf16f066ddaa37f20e8772eaac76b3393c28de20e06bc"),
        ("Segmentation.mlmodelc/metadata.json", 3_410, "88dbf0b07208fe142e1729c2b4c974ad3599fcb2ae5d5f18fce782b225384124"),
        ("Segmentation.mlmodelc/model.mil", 43_063, "d37e4ce30b406a6b34f765f769b9baed3178cc0c2b2e299c641daa43a052dd3f"),
        ("Segmentation.mlmodelc/weights/weight.bin", 5_959_360, "c3189a64946c75bc24fcb98afe89ad78c52bdbadfdf65e857fb1b81e2cc9fbb2"),
        ("plda-parameters.json", 89_416, "38ee28d4269c076cef254ee760bbd811f0738a92e0f01f9699ad372828c5de8f"),
        ("NOTICE.md", 4_247, "d8e53d399c5345cabc4763732ba096e7e18ff42c861d57b73edb73b0c9ce9356"),
    ]

    static let megabytes = Int((Double(files.reduce(0) { $0 + $1.size }) / 1_000_000).rounded(.up))
    static var folder: URL { home().appendingPathComponent("Models/voices") }
    static var ready: Bool { areWhole(in: folder) }

    /// Reading all of it takes a hundredth of a second, so there is no lighter check to keep in step with this one.
    private static func areWhole(in folder: URL) -> Bool {
        files.allSatisfy { file in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(file.path), options: .mappedIfSafe) else { return false }
            return data.count == file.size && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == file.sha256
        }
    }

    /// Downloads the models unless they are here already. They take their place only once complete.
    static func get() async throws {
        if ready { return }
        let manager = FileManager.default
        try manager.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let new = folder.deletingLastPathComponent().appendingPathComponent("voices.\(UUID().uuidString)")
        defer { try? manager.removeItem(at: new) }
        let session = URLSession(configuration: .ephemeral)
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for file in files {
                    group.addTask {
                        let (got, response) = try await session.download(from: source.appendingPathComponent(file.path))
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                        let place = new.appendingPathComponent(file.path)
                        try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try manager.moveItem(at: got, to: place)
                    }
                }
                try await group.waitForAll()
            }
        } catch {
            note(error)
            throw problem((error as? URLError)?.code == .badServerResponse
                ? "The models that tell voices apart are not available right now. Try again later."
                : "The models that tell voices apart could not be downloaded. Check your internet connection and try again.")
        }
        guard areWhole(in: new) else { throw problem("The models that tell voices apart did not download correctly. Try again.") }
        // Someone else may have put them in place meanwhile.
        if ready { return }
        try? manager.removeItem(at: folder)
        try manager.moveItem(at: new, to: folder)
    }

    static func load() async throws -> OfflineDiarizerModels {
        try await get()
        func model(_ name: String, _ units: MLComputeUnits = .all) async throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            return try await MLModel.load(contentsOf: folder.appendingPathComponent("\(name).mlmodelc"), configuration: configuration)
        }
        let plda = try JSONDecoder().decode(Plda.self, from: Data(contentsOf: folder.appendingPathComponent("plda-parameters.json")))
        return OfflineDiarizerModels(
            segmentationModel: try await model("Segmentation"), fbankModel: try await model("FBank", .cpuOnly),
            embeddingModel: try await model("Embedding"), pldaRhoModel: try await model("PldaRho"),
            pldaPsi: plda.psi, compilationDuration: 0
        )
    }

    private struct Plda: Decodable {
        struct Tensor: Decodable { let data_base64: Data }
        let tensors: [String: Tensor]
        var psi: [Double] { (tensors["psi"]?.data_base64 ?? Data()).withUnsafeBytes { $0.bindMemory(to: Float.self).map(Double.init) } }
    }
}
