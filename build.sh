#!/bin/bash
# Builds "NotchDeck.app" in build/. Needs the Apple Command Line Tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"
VERSION="0.23"
APP="build/NotchDeck.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>it.rocco.notchdeck</string>
  <key>CFBundleName</key><string>NotchDeck</string>
  <key>CFBundleExecutable</key><string>NotchDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>NotchDeck shows your next meetings.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>NotchDeck shows, adds and completes your reminders.</string>
  <key>NSLocationUsageDescription</key><string>NotchDeck shows the weather where you are.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>NotchDeck shows the weather where you are.</string>
  <key>NSCameraUsageDescription</key><string>NotchDeck shows the camera in the Mirror widget.</string>
  <key>NSAppleEventsUsageDescription</key><string>NotchDeck connects your VPN, brings your terminal windows to the front and syncs your notes with the Notes app, shows what Music, Spotify or VLC is playing and counts and empties the Trash through Finder.</string>
</dict></plist>
PLIST
# Check the one-time codes against the RFC 6238 test values before building.
cat > build/main.swift <<'SWIFT'
import Foundation
let totp = TOTP("otpauth://totp/test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8")!
precondition(totp.code(at: Date(timeIntervalSince1970: 59)) == "94287082")
precondition(totp.code(at: Date(timeIntervalSince1970: 1111111109)) == "07081804")
precondition(TOTP("gezd gnbv gy3t qojq gezd gnbv gy3t qojq")!.code(at: Date(timeIntervalSince1970: 59)) == "287082")
let sha256 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA"
precondition(TOTP("otpauth://totp/t?secret=\(sha256)&digits=8&algorithm=SHA256")!.code(at: Date(timeIntervalSince1970: 59)) == "46119246")
let sha512 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA"
precondition(TOTP("otpauth://totp/t?secret=\(sha512)&digits=8&algorithm=sha512")!.code(at: Date(timeIntervalSince1970: 59)) == "90693936")
precondition(TOTP("otpauth://totp/t?secret=\(sha256)&algorithm=MD5") == nil)
print("TOTP ok")
SWIFT
xcrun swiftc Sources/TOTP.swift build/main.swift -o build/totp-test
build/totp-test
rm build/totp-test build/main.swift
# Check the disk report: only cache folders are measured, heaviest first.
cat > build/main.swift <<'SWIFT'
import Foundation
let fm = FileManager.default
let home = fm.temporaryDirectory.appendingPathComponent("notchdeck-disk-\(getpid())")
defer { try? fm.removeItem(at: home) }
func make(_ rel: String, _ bytes: Int) {
    let url = home.appendingPathComponent(rel)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(count: bytes).write(to: url)
}
make("Library/Caches/big/a", 3_000_000)
make("Library/Caches/small/a", 100_000)
make(".npm/_cacache/index/a", 1_000_000)
make("Pictures/Photos Library.photoslibrary/a", 9_000_000)
make("Downloads/old.dmg", 9_000_000)
let found = DiskScan.scan(home: home).map { DiskScan.relative($0.url, home: home) }
precondition(found == ["Library/Caches/big", ".npm/_cacache/index", "Library/Caches/small"], "\(found)")
print("Disk scan ok")
SWIFT
xcrun swiftc Sources/DiskScan.swift build/main.swift -o build/disk-test
build/disk-test
rm build/disk-test build/main.swift
# Check how Docker's report is read: sizes in powers of 1000, the percentage after the reclaimable space.
cat > build/main.swift <<'SWIFT'
import Foundation
precondition(DockerCLI.bytes("0B") == 0)
precondition(DockerCLI.bytes("1.5kB") == 1_500)
precondition(DockerCLI.bytes("2.345GB") == 2_345_000_000)
precondition(DockerCLI.bytes("512MB (40%)") == 512_000_000)
precondition(DockerCLI.bytes("n/a") == nil)
let items = DockerCLI.parse("Images\t2.5GB\t1.2GB (48%)\nContainers\t0B\t0B\nLocal Volumes\t512MB\t512MB (100%)\nBuild Cache\t1GB\t2GB\nbroken line\n")
precondition(items.map(\.kind) == ["Images", "Containers", "Local Volumes", "Build Cache"], "\(items)")
precondition(items[0].size == 2_500_000_000 && items[0].reclaimable == 1_200_000_000)
precondition(items[3].reclaimable == 1_000_000_000, "reclaimable never above the size")
// Only the chosen kinds are pruned, containers before images and volumes.
precondition(DockerCLI.pruneCommands([]).isEmpty)
precondition(DockerCLI.pruneCommands(["Build Cache"]) == [["builder", "prune", "--all", "--force"]])
let order = DockerCLI.pruneCommands(["Local Volumes", "Images", "Containers"]).map { $0[0] }
precondition(order == ["container", "network", "image", "volume"], "\(order)")
// Images or volumes alone: the stopped containers holding them go first.
precondition(DockerCLI.pruneCommands(["Images"]).map { $0[0] } == ["container", "network", "image"])
precondition(DockerCLI.pruneCommands(["Build Cache", "Local Volumes"]).map { $0[0] } == ["container", "network", "volume", "builder"])
print("Docker report ok")
SWIFT
xcrun swiftc Sources/Docker.swift Sources/Shell.swift build/main.swift -o build/docker-test
build/docker-test
rm build/docker-test build/main.swift
# Check the texts behind the ⓘ of the cache and Docker rows.
cat > build/main.swift <<'SWIFT'
import Foundation
let xcode = DiskInfo.cache("Library/Developer/Xcode/DerivedData/NotchDeck-abcdefghij", italian: false)
precondition(xcode.what.contains("project NotchDeck"), xcode.what)
precondition(DiskInfo.cache("Library/Caches/com.spotify.client", italian: true).what.contains("Spotify"))
precondition(DiskInfo.cache("Library/Caches/Homebrew", italian: false).what.contains("Homebrew"))
precondition(DiskInfo.cache(".cache/huggingface", italian: false).ifDeleted.contains("GB"))
let unknown = DiskInfo.cache("Library/Caches/com.example.FooBar", italian: false)
precondition(unknown.what.contains("FooBar") && !unknown.ifDeleted.isEmpty, unknown.what)
precondition(DiskInfo.cache("Library/Logs/Foo", italian: true).what.hasPrefix("Registri"))
for kind in ["Images", "Containers", "Local Volumes", "Build Cache"] {
    precondition(!DiskInfo.docker(kind, italian: true).ifDeleted.isEmpty, kind)
}
print("Disk info ok")
SWIFT
xcrun swiftc Sources/DiskInfo.swift build/main.swift -o build/info-test
build/info-test
rm build/info-test build/main.swift
# Translation exists from macOS 15: weak-linked, so the app still starts on 14.
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos14.0 -Xlinker -weak_framework -Xlinker Translation Sources/*.swift -o "$APP/Contents/MacOS/NotchDeck"
# Ad-hoc signing ties the identity to the binary hash, so every build would lose the Privacy permissions: tie it to the bundle id.
codesign --force --sign - --requirements '=designated => identifier "it.rocco.notchdeck"' "$APP"
echo "Built: $PWD/$APP"
