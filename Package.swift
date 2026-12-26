// swift-tools-version: 6.0
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import PackageDescription

let package = Package(
    name: "AISpendPlan",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "AISpendPlan", targets: ["AISpendPlan"])],
    targets: [
        .target(name: "AISpendPlan"),
        .testTarget(name: "AISpendPlanTests", dependencies: ["AISpendPlan"], resources: [.copy("Resources")]),
    ]
)

// SHA-256 comes from CryptoKit on Apple systems, so an app there downloads nothing else. Linux has no CryptoKit: when the package is built on Linux, swift-crypto, Apple's
// open-source version of it, stands in (Apache License 2.0).
#if os(Linux)
package.dependencies.append(.package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"))
package.targets[0].dependencies.append(.product(name: "Crypto", package: "swift-crypto"))
#endif
