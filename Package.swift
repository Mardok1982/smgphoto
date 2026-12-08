// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SMGPhoto",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Stable Diffusion con Core ML (Apple, licenza MIT) per generare immagini sul Mac
        .package(url: "https://github.com/apple/ml-stable-diffusion", exact: "1.1.1")
    ],
    targets: [
        .executableTarget(
            name: "SMGPhoto",
            dependencies: [.product(name: "StableDiffusion", package: "ml-stable-diffusion")],
            path: "Sources/SMGPhoto"
        )
    ]
)
