import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "packages" / "website" / "docs"
TLA = Path(os.environ.get("TLA_BIN", ROOT / ".build" / "debug" / "tla"))

# The examples show what tla prints on a machine without TLAPS.
os.environ.pop("TLAPM_BACKENDS", None)
os.environ["PATH"] = os.pathsep.join(
    folder for folder in os.environ["PATH"].split(os.pathsep)
    if not (Path(folder) / "ls4").exists())

OVERRIDES = [
    ("quickstart.md", "var count: Int = 0\n\nfunc increment() {\n  if count >= 2", "Counter.swift"),
    ("coding-agents.md", "var count: Int = 0\n\nfunc increment() {\n  count += 1", "counter.swift"),
    ("how-it-works.md", "var count: Int = 0\n\nfunc increment() {\n  count += 1", "Counter.swift"),
    ("state-and-actions.md", "typealias Count = Int", "Members.swift"),
    ("state-and-actions.md", "var count: Int = 0\n\nfunc sum()", "Loops.swift"),
    ("state-and-actions.md", "var count: Int = 0\nfunc start()", "Deadlock2.swift"),
    ("types-and-bounds.md", "var xs: [Bool] = [true]", "collections.swift"),
    ("types-and-bounds.md", "var count: Int = 0\nfunc good()", "Skip.swift"),
    ("limits.md", "enum Item {", "Queue.swift"),
    ("limits.md", "func increment() {\n  if count >= 3 { return }", "Guarded.swift"),
]


def blocks_of(text):
    lines = text.splitlines()
    blocks = []
    i = 0
    while i < len(lines):
        m = re.match(r"^```(\S*)\s*$", lines[i])
        if m:
            j = i + 1
            while j < len(lines) and not lines[j].startswith("```"):
                j += 1
            blocks.append({
                "start": i, "end": j, "lang": m.group(1),
                "body": "\n".join(lines[i + 1:j]), "lines": lines[i + 1:j],
            })
            i = j + 1
        else:
            i += 1
    return lines, blocks


def normalize(text):
    out = []
    for line in text.splitlines():
        line = re.sub(r"\(?\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\)?", "<time>", line)
        line = line.replace("(<time>)", "<time>")
        line = re.sub(r"Finished in \d+s at", "Finished in 00s at", line)
        line = re.sub(r"Finished checking temporal properties in \d+ms at",
                      "Finished checking temporal properties in 0ms at", line)
        line = re.sub(r"Parsing file /.*/([\w.+-]+\.(?:swift|tla|cfg))",
                      r"Parsing file /\1", line)
        line = re.sub(r'File ".*/([\w.+-]+\.tla)"', r'File "/path/to/\1"', line)
        out.append(line.rstrip())
    return out


def missing_lines(expected, actual):
    exp = [line for line in normalize(expected) if line.strip()]
    act = normalize(actual)
    index = 0
    missing = []
    for line in exp:
        while index < len(act) and act[index] != line:
            index += 1
        if index == len(act):
            missing.append(line)
        else:
            index += 1
    return missing


RUN_TIMINGS = []


def run(command, cwd, timeout=60):
    started = time.monotonic()
    try:
        result = subprocess.run(command, cwd=cwd, shell=True, capture_output=True,
                                text=True, timeout=timeout)
        return result.returncode, result.stdout + result.stderr
    except subprocess.TimeoutExpired as error:
        output = (error.stdout or b"") + (error.stderr or b"")
        if isinstance(output, bytes):
            output = output.decode(errors="replace")
        return "timeout", output
    finally:
        RUN_TIMINGS.append((time.monotonic() - started, command))


def is_config_block(block):
    body = block["body"].strip()
    return bool(re.match(r"^(INIT|NEXT|SPECIFICATION|INVARIANT|INVARIANTS|PROPERTY|CONSTANT|CONSTRAINTS|SYMMETRY|VIEW|ALIAS|CHECK_DEADLOCK)\b", body)) and "---- MODULE" not in body


def shared_files():
    shared = {}
    for path in [DOCS / "checking-tla.md"]:
        lines, blocks = blocks_of(path.read_text())
        page = path.name
        for k, block in enumerate(blocks):
            before = "\n".join(lines[blocks[k - 1]["end"] + 1:block["start"]]) if k > 0 else "\n".join(lines[:block["start"]])
            if block["lang"] == "tla":
                m = re.search(r"----*\s*MODULE\s+(\w+)", block["body"])
                if m:
                    shared.setdefault(m.group(1) + ".tla", block["body"] + "\n")
            elif block["lang"] in ("text", "properties", "cfg") and is_config_block(block):
                m = re.search(r"`([\w./-]+\.cfg)`", before)
                if m:
                    shared.setdefault(m.group(1), block["body"] + "\n")
    shared.setdefault("Halt.cfg", "INIT Init\nNEXT Next\n")
    shared.setdefault("Lamp.cfg", "INIT Init\nNEXT Next\n")
    return shared


def find_name(page, block, k, blocks, lines, after_text=None):
    for p, prefix, name in OVERRIDES:
        if p == page and block["body"].startswith(prefix):
            return name
    body = block["body"]
    if block["lang"] == "tla":
        m = re.search(r"----*\s*MODULE\s+(\w+)", body)
        if m:
            return m.group(1) + ".tla"
    if block["lang"] == "swift":
        m = re.match(r"//\s*([\w./-]+\.swift)", body)
        if m:
            return m.group(1)
    before = "\n".join(lines[blocks[k - 1]["end"] + 1:block["start"]]) if k > 0 else "\n".join(lines[:block["start"]])
    after = "\n".join(lines[block["end"] + 1:blocks[k + 1]["start"]] if k + 1 < len(blocks) else lines[block["end"] + 1:])
    command_prose = ""
    if k + 1 < len(blocks) and blocks[k + 1]["lang"] in ("sh", "shell", "bash"):
        command_prose = blocks[k + 1]["body"]
    for chunk in (before, after, command_prose):
        m = re.search(r"(?:Save(?:\s+\w+){0,5}\s+as|Saved as|Create|Save the result as|Save it as)\s+`([\w./-]+\.swift)`", chunk, re.I)
        if m:
            return m.group(1)
    for chunk in (after, before, command_prose):
        m = re.search(r"\.build/debug/tla\s+(?:-\w+\s+)*([\w./-]+\.swift)", chunk)
        if m:
            return m.group(1)
    if after_text:
        m = re.search(r"\bmodule ([A-Za-z0-9_]+)", after_text)
        if m:
            return m.group(1) + ".swift"
    return None


def exit_code_from_prose(prose, subject=""):
    codes = set()
    for sentence in re.split(r"(?<=[.!?])\s+|\n", prose):
        if not re.search(r"\b(?:exit(?:s|ed)?\s+(?:with\s+)?(?:status\s+)?|exit code is|exit status is|status is)\d+", sentence):
            continue
        if not (subject in sentence or re.search(r"\b(?:command|run|it|the exit code|the exit status)\b", sentence, re.I)):
            continue
        for number in re.findall(r"\b(?:status|code)\s+(\d{1,3})\b|\bexits?\s+(?:with\s+)?(\d{1,3})\b", sentence):
            pass
        for number in re.findall(r"\b(\d{1,3})\b", sentence):
            codes.add(int(number))
    return codes


def swift_build_root():
    root = ROOT / ".build" / "debug"
    try:
        result = subprocess.run(
            ["swift", "build", "--show-bin-path"], cwd=ROOT, capture_output=True,
            text=True, timeout=60)
        if result.returncode == 0 and result.stdout.strip():
            root = Path(result.stdout.strip().splitlines()[-1])
    except (OSError, subprocess.TimeoutExpired):
        pass
    if root.name in ("Modules", "Products"):
        root = root.parent
    return root


def swift_library_flags(build):
    module_dirs = sorted({p.parent for p in build.rglob("TLA.swiftmodule")})
    include = [f"-I {shlex.quote(str(d))}" for d in module_dirs]
    if not include:
        include = [f"-I {shlex.quote(str(build))}"]
    libraries = sorted(p for p in build.rglob("libTLA.*") if p.is_file())
    if libraries:
        link = [f"-L {shlex.quote(str(d))}" for d in sorted({p.parent for p in libraries})]
        link.append("-lTLA")
    else:
        object_dirs = sorted(p for p in build.rglob("TLA.build") if p.is_dir())
        objects = sorted({o for d in object_dirs for o in d.rglob("*.o")})
        link = [shlex.quote(str(o)) for o in objects]
    return include, link


def build_artifact_listing(build):
    if not build.exists():
        return f"{build} does not exist"
    entries = []
    for path in sorted(build.rglob("*")):
        if path.name in ("TLA.swiftmodule", "TLA.build") or path.name.startswith("libTLA") or path.suffix == ".o":
            entries.append(str(path.relative_to(build)))
    if not entries:
        return f"no TLA build artifacts under {build}"
    shown = entries[:80]
    if len(entries) > len(shown):
        shown.append(f"... {len(entries) - len(shown)} more")
    return "\n".join(shown)


def check_swift_api_example(name, body, expected, sandbox):
    build = swift_build_root()
    source = sandbox / "api-example.swift"
    binary = sandbox / "api-example"
    source.write_text(body + "\n")
    include, link = swift_library_flags(build)
    if not link:
        listing = build_artifact_listing(build)
        return f"{name}: API example has no TLA library or object files to link\nBuild artifacts under {build}:\n{listing}"
    compile_command = " ".join(["swiftc", *include, shlex.quote(str(source)), "-o", shlex.quote(str(binary)), *link])
    rc, out = run(compile_command, sandbox, 120)
    if rc != 0:
        listing = build_artifact_listing(build)
        return f"{name}: API example does not compile\n{out}\nBuild artifacts under {build}:\n{listing}"
    rc, out = run(str(binary), sandbox, 60)
    miss = missing_lines(expected, out)
    if miss:
        return f"{name}: API example output differs: {miss[:3]}"
    if rc != 0:
        return f"{name}: API example exited with {rc}"
    return None


def check_user_docs():
    errors = []
    checked = 0
    skipped = 0
    shared = shared_files()
    pages = sorted(DOCS.glob("*.md"))
    for path in pages:
        page = path.name
        lines, blocks = blocks_of(path.read_text())
        if not blocks:
            continue
        sandbox = Path(tempfile.mkdtemp(prefix="tla-docs-"))
        try:
            examples = ROOT / "examples"
            if examples.exists():
                shutil.copytree(examples, sandbox / "examples")
            for name, content in shared.items():
                target = sandbox / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(content)
            claimed = set()
            for k, block in enumerate(blocks):
                lang = block["lang"]
                before = "\n".join(lines[blocks[k - 1]["end"] + 1:block["start"]]) if k > 0 else "\n".join(lines[:block["start"]])
                after = "\n".join(lines[block["end"] + 1:blocks[k + 1]["start"] if k + 1 < len(blocks) else len(lines)])
                next_text = blocks[k + 1] if k + 1 < len(blocks) and blocks[k + 1]["lang"] == "text" else None
                if lang in ("text", "properties", "cfg") and is_config_block(block):
                    m = re.search(r"`([\w./-]+\.cfg)`", before) or re.search(r"`([\w./-]+\.cfg)`", after)
                    if m:
                        target = sandbox / m.group(1)
                        target.parent.mkdir(parents=True, exist_ok=True)
                        target.write_text(block["body"] + "\n")
                    continue
                if lang in ("swift", "tla"):
                    if page == "api.md" and block["body"].startswith("import Foundation"):
                        if next_text is not None:
                            claimed.add(k + 1)
                            error = check_swift_api_example(f"{page} block {k}", block["body"], next_text["body"], sandbox)
                            checked += 1
                            if error:
                                errors.append(error)
                        continue
                    if block["body"].startswith(("import TLA", "dependencies: [", "let result = try TLA.prove", "let module = try TLA.parseModule", "var config = try TLA.parseConfig", "// Deviation")):
                        skipped += 1
                        if os.environ.get("LIST_SKIPPED"):
                            print(f"SKIP {page}: snippet {block['body'].splitlines()[0][:60]}")
                        continue
                    expected = None
                    if next_text is not None and (k + 1) not in claimed and not is_config_block(next_text):
                        cues = re.search(r"(run|running|prints|gives|reports|fails|passes|exit|output|finishes)", after, re.I)
                        if cues:
                            expected = next_text
                    name = find_name(page, block, k, blocks, lines, expected["body"] if expected else None)
                    if name is None:
                        skipped += 1
                        if os.environ.get("LIST_SKIPPED"):
                            print(f"SKIP {page}: unnamed {block['body'].splitlines()[0][:60]}")
                        continue
                    if page == "how-it-works.md" and block["lang"] == "tla":
                        rc, out = run(f"{TLA} Counter.swift -frame", sandbox)
                        checked += 1
                        miss = missing_lines(block["body"], out)
                        if miss:
                            errors.append(f"{page}: generated module missing lines: {miss[:4]}")
                        continue
                    if block["lang"] == "swift" and ("// Counter.swift" in block["body"] or page == "how-it-works.md") and expected is None:
                        pass
                    target = sandbox / name
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_text(block["body"] + "\n")
                    if expected is not None:
                        if re.search(r"^Error: [A-Za-z0-9_.-]+\.swift:\d+:\d+", expected["body"]):
                            expected_name = re.match(r"^Error: ([A-Za-z0-9_.-]+\.swift):", expected["body"]).group(1)
                            if expected_name != name:
                                skipped += 1
                                continue
                        flags = []
                        for m in re.finditer(r"(?:Running|Run|run)\s+`?\.build/debug/tla\s+([^`\n]*)", after):
                            for token in m.group(1).split():
                                if token.startswith("-") and token not in flags:
                                    flags.append(token)
                        if name == "DomainsFrame.swift" and "-frame" not in flags:
                            flags.append("-frame")
                        command = f"{TLA} {' '.join(flags)} {name}"
                        rc, out = run(command, sandbox)
                        miss = missing_lines(expected["body"], out)
                        checked += 1
                        claimed.add(k + 1)
                        if miss:
                            errors.append(f"{page}: {name}: missing output lines: {miss[:4]}")
                        after_expected = "\n".join(lines[expected["end"] + 1:blocks[k + 2]["start"] if k + 2 < len(blocks) else len(lines)])
                        prose = after + "\n" + after_expected
                        codes = exit_code_from_prose(prose, name)
                        if codes and rc not in codes:
                            errors.append(f"{page}: {name}: expected exit status {sorted(codes)}, got {rc}")
                    continue
                if lang in ("sh", "shell", "bash"):
                    commands = []
                    current = ""
                    for line in block["lines"]:
                        current += line + "\n"
                        if not line.rstrip().endswith("\\"):
                            commands.append(current.strip())
                            current = ""
                    for command in commands:
                        if not command or re.match(r"^(git clone|cd |swift |npm |curl |export |/usr/bin/time|TLA_BIN=|node |#)", command):
                            continue
                        if "<file>" in command or "conformance " in command or "tla same <" in command:
                            skipped += 1
                            if os.environ.get("LIST_SKIPPED"):
                                print(f"SKIP {page}: command {command.splitlines()[0][:60]}")
                            continue
                        cmd = command.replace(".build/debug/tla", str(TLA))
                        if cmd.startswith("tla "):
                            cmd = str(TLA) + cmd[3:]
                        rc, out = run(cmd, sandbox)
                        expected = next_text if next_text is not None and (k + 1) not in claimed else None
                        if expected is not None:
                            miss = missing_lines(expected["body"], out)
                            checked += 1
                            claimed.add(k + 1)
                            if miss:
                                errors.append(f"{page}: {command.splitlines()[0]}: missing output lines: {miss[:4]}")
                        if expected is not None:
                            after_expected = "\n".join(lines[expected["end"] + 1:blocks[k + 2]["start"] if k + 2 < len(blocks) else len(lines)])
                        else:
                            after_expected = ""
                        prose = after + "\n" + after_expected
                        codes = exit_code_from_prose(prose, command)
                        if codes and rc not in codes:
                            errors.append(f"{page}: {command.splitlines()[0]}: expected exit status {sorted(codes)}, got {rc}")
                        checked += 1
        finally:
            shutil.rmtree(sandbox, ignore_errors=True)
    if RUN_TIMINGS:
        print("check-docs: slowest examples:")
        for elapsed, command in sorted(RUN_TIMINGS, reverse=True)[:5]:
            print(f"  {elapsed:.1f}s {command}")
    return errors, checked, skipped


def find_tla_ts_docs():
    candidates = []
    if os.environ.get("TLA_TS_DIR"):
        candidates.append(Path(os.environ["TLA_TS_DIR"]))
    candidates.append(ROOT.parent / "ref" / "aiden")
    for candidate in candidates:
        for base in (candidate, candidate / "packages"):
            docs = base / "website" / "docs"
            if docs.exists():
                return docs.parent.parent.parent
    return None


def tla_ts_fixtures():
    return {
        ("checking-tla.md", "Counter"): "INIT Init\nNEXT Next\nCONSTANT Limit = 3\nINVARIANT Small\n",
        ("checking-tla.md", "Stop"): "INIT Init\nNEXT Next\n",
        ("how-it-works.md", "Counter"): "INIT Init\nNEXT Next\nINVARIANT small\n",
    }


def semantic_output(text):
    lines = []
    for line in normalize(text):
        if not line.strip():
            continue
        if re.match(r"^(TLC2 Version|Running breadth-first|Parsing file|Semantic processing of module|Linting of module|Finished in|Progress\(|Trace exploration spec path|Starting SANY|SANY finished|@!@!@)", line):
            continue
        lines.append(line)
    return lines


def check_tla_ts():
    errors = []
    checked = 0
    skipped = 0
    repo = find_tla_ts_docs()
    if repo is None:
        print("check-docs: tla-ts docs not found; skipping TLA+ comparison")
        return errors, 0, 0
    cli = repo / "packages" / "tla-ts" / "src" / "cli.ts"
    bun = shutil.which("bun")
    if not cli.exists() or bun is None:
        print("check-docs: tla-ts cli or bun not found; skipping TLA+ comparison")
        return errors, 0, 0
    fixtures = tla_ts_fixtures()
    docs = repo / "packages" / "website" / "docs"
    for page in ("checking-tla.md", "how-it-works.md", "proving.md"):
        path = docs / page
        if not path.exists():
            continue
        lines, blocks = blocks_of(path.read_text())
        for k, block in enumerate(blocks):
            if block["lang"] != "tla":
                skipped += 1
                continue
            m = re.search(r"----*\s*MODULE\s+(\w+)", block["body"])
            if not m:
                skipped += 1
                continue
            module = m.group(1)
            key = (page, module)
            if key not in fixtures:
                skipped += 1
                continue
            with tempfile.TemporaryDirectory(prefix="tla-docs-ref-") as temp:
                temp = Path(temp)
                (temp / f"{module}.tla").write_text(block["body"] + "\n")
                (temp / f"{module}.cfg").write_text(fixtures[key])
                swift_rc, swift_out = run(f"{TLA} -fp 0 -seed 0 {module}.tla", temp, 60)
                ts_rc, ts_out = run(f"{bun} {cli} -fp 0 -seed 0 {module}.tla", temp, 60)
                checked += 1
                if swift_rc != ts_rc:
                    errors.append(f"tla-ts {page} {module}: exit codes differ: tla-swift {swift_rc}, tla-ts {ts_rc}")
                    continue
                left = semantic_output(swift_out)
                right = semantic_output(ts_out)
                if left != right:
                    errors.append(f"tla-ts {page} {module}: outputs differ\n  tla-swift: {left[:6]}\n  tla-ts: {right[:6]}")
    return errors, checked, skipped


def main():
    if not TLA.exists():
        print(f"check-docs: missing {TLA}; build with swift build first", file=sys.stderr)
        return 1
    errors, checked, skipped = check_user_docs()
    for error in errors:
        print("FAIL " + error)
    ref_errors, ref_checked, ref_skipped = check_tla_ts()
    for error in ref_errors:
        print("FAIL " + error)
    print(f"check-docs: checked {checked} blocks, skipped {skipped}; tla-ts blocks checked {ref_checked}, skipped {ref_skipped}")
    return 1 if errors or ref_errors else 0


if __name__ == "__main__":
    sys.exit(main())
