import Foundation

private let testBranchPrefix = "refs/heads/swarm-"

struct CommitRules {
  let email: String
  let blocked: [String]
  private let subject, attribution, secret, home, swift, forbidden: Pattern

  init(email: String, blocked: [String]) throws {
    subject = try Pattern(
      #"^(feat|fix|perf|refactor|test|docs|build|ci|chore)(\([A-Za-z0-9._/-]+\))?: (.+)$"#)
    attribution = try Pattern(
      #"co-authored-by\s*:|(?<!\p{L})generated\s+(with|by)(?!\p{L})|\b(a[i]|b[o]t|open[a]i|chat[g]pt|g[p]t\d*|co[d]ex|cl[a]ude|anthr[o]pic|co[p]ilot|ge[m]ini|a[i]der|cu[r]sor (a[i]|ide)|(?-i:Cu[r]sor)|win[d]surf|deep[s]eek)\b"#,
      ignoringCase: true)
    secret = try Pattern(
      #"(gh[pousr]_|github_pat_)[A-Za-z0-9_]{20}|(AKIA|ASIA)[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|xox[abprs]-[A-Za-z0-9-]{10}|AIza[A-Za-z0-9_]{30}"#
    )
    home = try Pattern(#"/(Users|home)/[A-Za-z0-9._-]"#)
    swift = try Pattern(
      #"(^|[^A-Za-z0-9_])(try|as)!|[/][/].*(TODO|FIXME)|(?=.*fatalError\().*(not implemented|[Uu]nimplemented|placeholder|not supported yet|TODO|FIXME)"#
    )
    forbidden = try Pattern(
      #"(^|/)(\.build|node_modules|dist|DerivedData|\.swiftpm|states)/|\.(o|class|swiftmodule|log|orig|rej)$|(^|/)(\.DS_Store$|_Temp)|_TTrace_[^/]*$"#
    )
    self.email = email.lowercased()
    self.blocked = blocked.filter { !isBlank($0) }.map { $0.lowercased() }
  }

  func checkIdentity(author: String, committer: String) throws {
    if !email.isEmpty && (author.lowercased() != email || committer.lowercased() != email) {
      throw ScriptError("Author and committer must both use tla.requiredEmail")
    }
  }

  private func checkText(_ line: String) throws {
    let lower = line.lowercased()
    if blocked.contains(where: { lower.contains($0) }) || attribution.isFound(in: line) {
      throw ScriptError("Blocked text or attribution")
    }
  }

  func checkMessage(_ message: String, editing: Bool = false) throws {
    let body = lines(of: message).prefix {
      !editing || $0 != "# ------------------------ >8 ------------------------"
    }
    .filter { !editing || !$0.hasPrefix("#") }
    guard let title = body.first(where: { !isBlank($0) }), title.unicodeScalars.count <= 100,
      !title.hasSuffix("."), let summary = subject.firstMatch(in: title)?[3],
      let word = summary.split(separator: " ").first
    else {
      throw ScriptError("Expected type(scope): summary, at most 100 characters, no final period")
    }
    let verbs = """
      Add Allow Apply Avoid Build Bump Cache Change Check Clarify Clean Compare Convert Copy
      Create Delete Detect Disable Document Drop Emit Enable Ensure Expand Expose Extract Fail
      Fix Guard Handle Hide Ignore Implement Improve Include Increase Introduce Keep Limit Load
      Log Make Mark Match Mention Merge Move Normalize Omit Optimize Parse Pass Port Preserve
      Prevent Print Reduce Refactor Reject Release Remove Rename Replace Report Resolve Restore
      Return Revert Rewrite Run Set Simplify Skip Sort Speed Split Start Stop Store Support
      Switch Test Throw Tighten Track Trim Unify Update Upgrade Use Validate Wrap Write
      """
    if verbs.split(whereSeparator: \.isWhitespace).contains(word) {
      throw ScriptError("Start the summary with a lowercase verb")
    }
    for line in body { try checkText(line) }
  }

  func checkPath(_ path: String, newSize: Int?) throws {
    if forbidden.isFound(in: path) {
      throw ScriptError("Refusing generated or temporary file: \(path)")
    }
    if let newSize, newSize > 1_048_576 { throw ScriptError("\(path) exceeds 1 MB") }
  }

  func checkLine(_ line: String, isSwift: Bool, inString: Bool) throws {
    try checkText(line)
    if secret.isFound(in: line) { throw ScriptError("Possible secret") }
    if home.isFound(in: line) { throw ScriptError("Home folder path") }
    if inString { return }
    if ["<<<<<<<", "=======", ">>>>>>>"].contains(where: line.hasPrefix) {
      throw ScriptError("Conflict marker")
    }
    if line.hasSuffix(" ") || line.hasSuffix("\t") { throw ScriptError("Trailing whitespace") }
    if isSwift && swift.isFound(in: line) {
      throw ScriptError("Forced operation or unfinished Swift code")
    }
  }
}

func checkPatch(_ patch: String, path: String, source: [String], rules: CommitRules) throws {
  var inside = false
  var skipped = Set<Int>()
  for (index, line) in source.enumerated() {
    if line.components(separatedBy: "\"\"\"").count.isMultiple(of: 2) {
      inside.toggle()
    } else if inside {
      skipped.insert(index + 1)
    }
  }
  var number = 0
  for line in lines(of: patch) {
    if line.hasPrefix("@@ ") {
      let fields = line.split(separator: " ")
      guard fields.count >= 3, let start = Int(fields[2].dropFirst().prefix(while: \.isNumber))
      else { throw ScriptError("Invalid diff for \(path)") }
      number = start
    } else if number > 0 && line.hasPrefix("+") {
      do {
        try rules.checkLine(
          String(line.dropFirst()), isSwift: path.hasSuffix(".swift"),
          inString: skipped.contains(number))
      } catch { throw ScriptError("\(path):\(number): \(error)") }
      number += 1
    } else if line.hasPrefix(" ") {
      number += 1
    }
  }
}

func checkMain(status: String, failedJobs: String, repair: Bool) throws {
  if status.hasPrefix("completed ") && (status != "completed success" || !failedJobs.isEmpty)
    && !repair
  {
    throw ScriptError("Main CI failed. Set TLA_FIX_MAIN=1 only to push a repair.")
  }
}

struct CommitRepository {
  var directory: URL?

  private func git(_ arguments: [String], optional: Bool = false) throws -> String {
    let result = try runCommand(["git", "--literal-pathspecs"] + arguments, in: directory)
    if optional && result.exitCode == 1 { return "" }
    guard result.exitCode == 0 else { throw ScriptError("Git check failed: \(result.errorOutput)") }
    return result.output
  }

  func checkChanges(_ rules: CommitRules, revision: String) throws {
    let diff =
      (revision.isEmpty
        ? ["diff", "--cached"] : ["diff-tree", "--root", "--no-commit-id", "-r", revision])
      + ["--no-renames", "--no-color", "--no-ext-diff", "--no-textconv"]
    let files = try git(diff + ["--name-status", "-z"]).split(separator: "\0")
    guard files.count.isMultiple(of: 2) else { throw ScriptError("Invalid Git file list") }
    for i in stride(from: 0, to: files.count, by: 2) where files[i] != "D" {
      let path = String(files[i + 1])
      let blob = "\(revision):\(path)"
      var size: Int?
      if files[i] == "A" {
        guard let bytes = Int(trimmingTrailingWhitespace(try git(["cat-file", "-s", blob]))) else {
          throw ScriptError("Cannot read size of \(path)")
        }
        size = bytes
      }
      try rules.checkPath(path, newSize: size)
      let patch = try git(diff + ["-p", "-U0", "--", path])
      let isSwift = path.hasSuffix(".swift")
      let source = isSwift ? lines(of: try git(["cat-file", "blob", blob])) : []
      try checkPatch(patch, path: path, source: source, rules: rules)
    }
  }

  func checkRange(_ range: String, rules: CommitRules) throws {
    let parts = range.components(separatedBy: "..")
    let revisions = parts.count == 2 && parts[0].allSatisfy({ $0 == "0" }) ? parts[1] : range
    guard !revisions.isEmpty, !revisions.hasPrefix("-") else { throw ScriptError("Invalid range") }
    var failures: [String] = []
    for sha in lines(of: try git(["rev-list", "--reverse", revisions, "--"])) {
      do {
        let fields = try git(["log", "-1", "--format=%ae%x00%ce%x00%P%x00%B", sha]).components(
          separatedBy: "\0")
        guard fields.count == 4, !fields[2].contains(" ") else {
          throw ScriptError("Invalid or merge commit")
        }
        try rules.checkIdentity(author: fields[0], committer: fields[1])
        try rules.checkMessage(fields[3])
        try checkChanges(rules, revision: sha)
      } catch { failures.append("\(sha): \(error)") }
    }
    if !failures.isEmpty { throw ScriptError(failures.joined(separator: "\n")) }
  }

  func pushRange(_ update: String) throws -> String {
    let fields = update.split(separator: " ")
    guard fields.count == 4 else {
      throw ScriptError("Push to main or a new vX.Y.Z tag only")
    }
    let localSha = String(fields[1])
    let remoteRef = String(fields[2])
    let remoteSha = String(fields[3])
    if remoteRef.hasPrefix("refs/tags/") {
      let tag = String(remoteRef.dropFirst("refs/tags/".count))
      let semver = try Pattern(#"^v\d+\.\d+\.\d+$"#)
      guard semver.isFound(in: tag) else {
        throw ScriptError("Only vX.Y.Z release tags are allowed")
      }
      guard [40, 64].contains(localSha.count), localSha.allSatisfy(\.isHexDigit),
        localSha.contains(where: { $0 != "0" })
      else {
        throw ScriptError("Cannot delete a release tag")
      }
      guard [40, 64].contains(remoteSha.count), remoteSha.allSatisfy({ $0 == "0" }) else {
        throw ScriptError("Cannot overwrite an existing release tag")
      }
      let mainRef =
        (try? git(["rev-parse", "--verify", "refs/remotes/origin/main"])) != nil
        ? "refs/remotes/origin/main" : "refs/heads/main"
      do {
        _ = try git(["merge-base", "--is-ancestor", localSha, mainRef])
      } catch {
        throw ScriptError("Release tag must point to a commit on main")
      }
      return ""
    }
    if remoteRef.hasPrefix(testBranchPrefix) {
      return localSha.allSatisfy { $0 == "0" } ? "" : "refs/remotes/origin/main..\(localSha)"
    }
    guard remoteRef == "refs/heads/main" else {
      throw ScriptError("Push to main, or to a temporary swarm-* branch for CI")
    }
    for sha in [localSha, remoteSha] {
      guard [40, 64].contains(sha.count), sha.allSatisfy(\.isHexDigit),
        sha.contains(where: { $0 != "0" })
      else { throw ScriptError("Cannot create or delete main") }
    }
    do {
      _ = try git(["merge-base", "--is-ancestor", remoteSha, localSha])
    } catch { throw ScriptError("Fetch main and rebase before pushing. Fast-forward required.") }
    return "\(remoteSha)..\(localSha)"
  }

  func checkPush() throws {
    guard try git(["status", "--porcelain"]).isEmpty else {
      throw ScriptError("Commit or stash changes first")
    }
    let url = try git(["config", "--get", "remote.origin.url"], optional: true)
    let origin = try Pattern(#"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$"#)
    guard let repo = origin.firstMatch(in: trimmingTrailingWhitespace(url))?[1] else { return }
    let latest = try runCommand([
      "gh", "run", "list", "-R", repo, "--workflow", "ci.yml", "--branch", "main", "--limit", "1",
      "--json", "databaseId,status,conclusion", "--jq",
      #".[0] // empty | [.databaseId,.status,.conclusion] | @tsv"#,
    ])
    guard latest.exitCode == 0, let row = lines(of: latest.output).first else { return }
    let fields = row.components(separatedBy: "\t")
    guard fields.count == 3, fields[1] == "completed" else { return }
    let jobs = try runCommand([
      "gh", "api", "repos/\(repo)/actions/runs/\(fields[0])/jobs", "--paginate",
      "--jq", #".jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | .name"#,
    ])
    try checkMain(
      status: fields[1] + " " + fields[2], failedJobs: jobs.output,
      repair: ProcessInfo.processInfo.environment["TLA_FIX_MAIN"] == "1")
  }

  func check(_ arguments: [String]) throws {
    let rules = try CommitRules(
      email: String(git(["config", "--get", "tla.requiredEmail"], optional: true).dropLast()),
      blocked: lines(of: git(["config", "--get-all", "tla.blockedPattern"], optional: true)))
    switch arguments {
    case ["--staged"]:
      func address(_ name: String) throws -> String {
        let ident = try git(["var", "GIT_\(name)_IDENT"])
        guard let start = ident.lastIndex(of: "<"), let end = ident.lastIndex(of: ">"), start < end
        else { throw ScriptError("Invalid Git identity") }
        return String(ident[ident.index(after: start)..<end])
      }
      try rules.checkIdentity(author: address("AUTHOR"), committer: address("COMMITTER"))
      try checkChanges(rules, revision: "")
    case ["--pre-push"]:
      let updates = lines(
        of: String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self))
      for update in updates {
        let range = try pushRange(update)
        if !range.isEmpty { try checkRange(range, rules: rules) }
      }
      let isOnlyTested = updates.allSatisfy { update in
        update.split(separator: " ").dropFirst(2).first?.hasPrefix(testBranchPrefix) == true
      }
      if !isOnlyTested { try checkPush() }
    default:
      if arguments.count == 2 && arguments[0] == "--message" {
        try rules.checkMessage(readText(URL(fileURLWithPath: arguments[1])), editing: true)
      } else if arguments.count == 1 {
        try checkRange(arguments[0], rules: rules)
      } else {
        throw ScriptError("Expected RANGE, --message FILE, --staged or --pre-push")
      }
    }
  }
}
