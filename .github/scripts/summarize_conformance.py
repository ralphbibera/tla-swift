#!/usr/bin/env python3
import argparse
import pathlib
import re
from collections import defaultdict

TLC_PREFIX = "/packages/conformance/test/tlc/"
RESULT_RE = re.compile(r"^(PASS|FAIL) (.*)$")
TOTAL_RE = re.compile(r"^(\d+) passed, (\d+) failed$")
GOT_ZERO_RE = re.compile(r"Expected exit [1-9]\d*, got 0\b")
REFUSED_RE = re.compile(r"Expected exit 0, got [1-9]\d*\b")
SIGNAL_RE = re.compile(r"Checker killed by signal")


def normalized_case(label):
    match = re.search(re.escape(TLC_PREFIX) + r"(.+)$", label)
    relative = match.group(1) if match else label
    if " [" in relative and relative.endswith("]"):
        path, context = relative.rsplit(" [", 1)
        return f"tlc/{path} [{context[:-1]}]", f"tlc/{path}"
    return f"tlc/{relative}", f"tlc/{relative}"


def folder_for(path):
    relative = path[len("tlc/") :] if path.startswith("tlc/") else path
    parts = relative.split("/")
    if parts[0] == "generated" and len(parts) > 1:
        return f"generated/{parts[1]}"
    return parts[0] if parts else "."


def clean(value):
    return " ".join(str(value).split())


def parse_log(path):
    records = []
    current = None
    complete = False

    def finish():
        nonlocal current
        if current is None:
            return
        case, module_path = normalized_case(current["label"])
        current["case"] = case
        current["path"] = module_path
        current["folder"] = folder_for(module_path)
        records.append(current)
        current = None

    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.rstrip("\r")
        if TOTAL_RE.match(line):
            finish()
            complete = True
            continue
        result = RESULT_RE.match(line)
        if result:
            finish()
            status, body = result.groups()
            if status == "PASS":
                current = {
                    "status": status,
                    "label": body,
                    "reason": "",
                    "expected": "",
                    "actual": "",
                }
            else:
                if ": " in body:
                    label, reason = body.split(": ", 1)
                else:
                    label, reason = body, ""
                current = {
                    "status": status,
                    "label": label,
                    "reason": reason,
                    "expected": "",
                    "actual": "",
                }
        elif current is not None and current["status"] == "FAIL":
            if line.startswith("- ") and not current["expected"]:
                current["expected"] = line[2:]
            elif line.startswith("+ ") and not current["actual"]:
                current["actual"] = line[2:]
    finish()
    return records, complete


def path_from_case(case):
    value = case
    if value.startswith("tlc/"):
        value = value[len("tlc/") :]
    if " [" in value and value.endswith("]"):
        value = value.rsplit(" [", 1)[0]
    return value


def parse_previous_failures(path):
    failures = set()
    if not path.is_file():
        return failures
    for index, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines()):
        if index == 0 or not line.strip():
            continue
        failures.add(line.split("\t", 1)[0])
    return failures


def markdown_escape(value):
    return str(value).replace("|", "\\|").replace("\n", " ")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--logs", required=True, type=pathlib.Path)
    parser.add_argument("--expected-shards", required=True, type=int)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--previous-failures", type=pathlib.Path)
    parser.add_argument("--previous-commit", default="")
    parser.add_argument("--commits-file", type=pathlib.Path)
    parser.add_argument("--out-failures", required=True, type=pathlib.Path)
    parser.add_argument("--out-lost-files", type=pathlib.Path)
    parser.add_argument("--out-summary", required=True, type=pathlib.Path)
    args = parser.parse_args()

    logs = sorted(args.logs.glob("result-*.log"))
    records = []
    incomplete_logs = []
    for log in logs:
        parsed, complete = parse_log(log)
        records.extend(parsed)
        if not complete:
            incomplete_logs.append(log.name)

    if len(logs) < args.expected_shards:
        missing = args.expected_shards - len(logs)
    else:
        missing = 0

    totals = defaultdict(lambda: {"passed": 0, "failed": 0})
    failures = []
    got_zero = 0
    refused = 0
    signalled = 0
    passed = 0
    failed = 0

    for record in records:
        bucket = totals[record["folder"]]
        if record["status"] == "PASS":
            passed += 1
            bucket["passed"] += 1
        else:
            failed += 1
            bucket["failed"] += 1
            failures.append(record)
            if GOT_ZERO_RE.search(record["reason"]):
                got_zero += 1
            if REFUSED_RE.search(record["reason"]):
                refused += 1
            if SIGNAL_RE.search(record["reason"]):
                signalled += 1

    args.out_failures.parent.mkdir(parents=True, exist_ok=True)
    with args.out_failures.open("w", encoding="utf-8") as handle:
        handle.write("case\treason\texpected\tactual\n")
        for record in failures:
            handle.write(
                "\t".join(
                    clean(value)
                    for value in (
                        record["case"],
                        record["reason"],
                        record["expected"],
                        record["actual"],
                    )
                )
                + "\n"
            )

    previous = parse_previous_failures(args.previous_failures) if args.previous_failures else set()
    current_failures = {record["case"] for record in failures}
    lost = sorted(current_failures - previous) if args.previous_commit else []
    if args.out_lost_files:
        args.out_lost_files.parent.mkdir(parents=True, exist_ok=True)
        lost_paths = sorted({path_from_case(case) for case in lost})
        args.out_lost_files.write_text(
            "".join(f"{path}\n" for path in lost_paths), encoding="utf-8"
        )

    lines = [
        "# Conformance replay",
        "",
        f"- Commit: `{args.commit}`",
        f"- Shards completed: {len(logs) - len(incomplete_logs)}/{args.expected_shards}"
        + (f" ({missing} missing)" if missing else ""),
        f"- Total: {passed + failed}",
        "",
        "| Folder | Passed | Failed | Total |",
        "| --- | ---: | ---: | ---: |",
    ]
    for folder in sorted(totals):
        bucket = totals[folder]
        lines.append(
            f"| {markdown_escape(folder)} | {bucket['passed']} | {bucket['failed']} | "
            f"{bucket['passed'] + bucket['failed']} |"
        )
    lines.extend(
        [
            "",
            "| Measure | Count |",
            "| --- | ---: |",
            f"| Passed | {passed} |",
            f"| Failed | {failed} |",
            f"| Broken specs that pass (expected error, got 0) | {got_zero} |",
            f"| Correct specs refused | {refused} |",
            f"| Processes killed by a signal | {signalled} |",
            "",
        ]
    )

    if args.previous_commit:
        lines.append(f"## Lost since {args.previous_commit[:12]}")
        lines.append("")
        if lost:
            lines.append(f"{len(lost)} case(s) that passed in the previous run now fail:")
            lines.append("")
            for case in lost[:200]:
                lines.append(f"- `{case}`")
            if len(lost) > 200:
                lines.append(f"- ... and {len(lost) - 200} more in the failure artifact")
        else:
            lines.append("No lost cases.")
        if args.commits_file and args.commits_file.is_file():
            commits = [
                line for line in args.commits_file.read_text(encoding="utf-8").splitlines() if line
            ]
            if commits:
                lines.append("")
                lines.append("Commits between the two runs:")
                lines.append("")
                lines.extend(commits)
    else:
        lines.append("## Baseline")
        lines.append("")
        lines.append("No previous finished run failure list was available.")

    if missing or incomplete_logs:
        lines.extend(
            [
                "",
                "## Incomplete shards",
                "",
                f"Missing shard logs: {missing}",
            ]
        )
        for name in incomplete_logs:
            lines.append(f"- `{name}` did not finish")

    args.out_summary.parent.mkdir(parents=True, exist_ok=True)
    with args.out_summary.open("a", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")

    if lost or missing or incomplete_logs:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
