/// tla-ts src/tlc/version.ts
// Renamed from Version.swift to avoid basename collision with src/Version.swift.
// `enum TlcVersion` lives in src/Version.swift and `getTlcVersion(_:)` in src/cli/Run.swift (tla target).
import Foundation

private func findTlcJarGitTag(_ manifest: String) -> String? {
  let lines = manifest.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" }
  let prefix = Array("X-Git-Tag:".utf8)
  for line in lines {
    let bytes = Array(String(line).utf8)
    guard bytes.count >= prefix.count && bytes[..<prefix.count].elementsEqual(prefix) else {
      continue
    }
    var index = prefix.count
    while index < bytes.count && bytes[index] == 0x20 { index += 1 }
    var end = index
    while end < bytes.count
      && bytes[end] != 0x20
      && bytes[end] != 0x09
      && bytes[end] != 0x0a
      && bytes[end] != 0x0d
      && bytes[end] != 0x0c
      && bytes[end] != 0x0b
    {
      end += 1
    }
    return String(decoding: bytes[index..<end], as: UTF8.self)
  }
  return nil
}

func getTlcJarVersion(_ jar: String?) throws -> TlcVersion {
  guard let jar, FileManager.default.fileExists(atPath: jar) else { return .master }
  guard let bytes = try readJarEntry(jar, "META-INF/MANIFEST.MF") else { return .master }
  let manifest = String(decoding: bytes, as: UTF8.self)
  return findTlcJarGitTag(manifest) == "v1.7.4" ? .v174 : .master
}
