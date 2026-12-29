// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "supavector-search-model",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SupaVectorSearch", targets: ["SupaVectorSearch"])
    ],
    targets: [
        .target(name: "SupaVectorSearch"),
        // Measures the library on public test sets and on our own questions. See BENCHMARKS.md.
        .executableTarget(name: "benchmark", dependencies: ["SupaVectorSearch"], resources: [.copy("questions.json")]),
        .testTarget(name: "SupaVectorSearchTests", dependencies: ["SupaVectorSearch"]),
    ]
)
