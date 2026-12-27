#!/usr/bin/env python3
import argparse
import json
import os
import pathlib
import re
import subprocess
import tempfile
import time
from collections import defaultdict


def run(command, *, check=True, input_text=None):
    result = subprocess.run(
        command,
        input=input_text,
        text=True,
        capture_output=True,
    )
    if check and result.returncode != 0:
        raise SystemExit(
            f"command failed ({result.returncode}): {' '.join(command)}\n"
            f"{result.stdout}{result.stderr}"
        )
    return result


def normalize_file(value):
    value = value.strip()
    if not value:
        return ""
    if "\t" in value:
        value = value.split("\t", 1)[0]
    if " [" in value and value.endswith("]"):
        value = value.rsplit(" [", 1)[0]
    marker = "/packages/conformance/test/tlc/"
    if marker in value:
        value = value.split(marker, 1)[1]
    if value.startswith("tlc/"):
        value = value[len("tlc/") :]
    return value.lstrip("/")


def read_files(args):
    values = []
    if args.files:
        values.extend(args.files.splitlines())
    if args.files_file:
        values.extend(args.files_file.read_text(encoding="utf-8").splitlines())
    files = []
    seen = set()
    for value in values:
        path = normalize_file(value)
        if path and path not in seen:
            seen.add(path)
            files.append(path)
    return files


def batches(files, max_chars):
    chunks = []
    current = []
    size = 0
    for path in files:
        if current and size + len(path) + 1 > max_chars:
            chunks.append(current)
            current = []
            size = 0
        current.append(path)
        size += len(path) + 1
    if current:
        chunks.append(current)
    return chunks


def commit_subject(commit):
    result = run(["git", "log", "-1", "--format=%h %s", commit])
    return result.stdout.strip()


def dispatch_worker(repo, ref, workflow, commit, files):
    payload = json.dumps({"commit": commit, "files": "\n".join(files)})
    result = run(
        [
            "gh",
            "workflow",
            "run",
            workflow,
            "--repo",
            repo,
            "--ref",
            ref,
            "--json",
        ],
        input_text=payload,
    )
    match = re.search(r"/actions/runs/(\d+)", result.stdout + result.stderr)
    if not match:
        raise SystemExit(f"Could not find run id for worker dispatch:\n{result.stdout}{result.stderr}")
    return match.group(1)


def wait_for_runs(repo, run_ids):
    pending = set(run_ids)
    completed = {}
    while pending:
        for run_id in list(pending):
            result = run(
                ["gh", "run", "view", run_id, "--repo", repo, "--json", "status,conclusion,url"]
            )
            data = json.loads(result.stdout)
            if data.get("status") == "completed":
                completed[run_id] = data
                pending.remove(run_id)
        if pending:
            time.sleep(5)
    return completed


def result_for_run(repo, run_id):
    directory = pathlib.Path(tempfile.mkdtemp(prefix=f"bisect-{run_id}-"))
    result = run(
        ["gh", "run", "download", run_id, "--repo", repo, "--name", "bisect-result", "--dir", str(directory)],
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(f"Could not download result for worker run {run_id}:\n{result.stderr}")
    path = directory / "results.tsv"
    if not path.is_file():
        raise SystemExit(f"Worker run {run_id} produced no results.tsv")
    statuses = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        name, status = line.split("\t", 1)
        statuses[name] = status
    return statuses


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "ralphbibera/tla-swift"))
    parser.add_argument("--ref", default="main")
    parser.add_argument("--good", required=True)
    parser.add_argument("--bad", required=True)
    parser.add_argument("--files")
    parser.add_argument("--files-file", type=pathlib.Path)
    parser.add_argument("--worker-workflow", default="conformance-bisect-worker.yml")
    parser.add_argument("--max-chars", type=int, default=20000)
    parser.add_argument("--out", type=pathlib.Path)
    args = parser.parse_args()

    files = read_files(args)
    if not files:
        raise SystemExit("No fixture files supplied")
    commits_result = run(
        ["git", "rev-list", "--reverse", "--first-parent", f"{args.good}..{args.bad}"]
    )
    commits = [line for line in commits_result.stdout.splitlines() if line]
    if not commits:
        raise SystemExit(f"No commits between {args.good} and {args.bad}")
    print(f"Bisecting {len(files)} files across {len(commits)} commits")

    low = {path: -1 for path in files}
    high = {path: len(commits) - 1 for path in files}

    round_number = 0
    while True:
        groups = defaultdict(list)
        for path in files:
            if low[path] + 1 < high[path]:
                groups[(low[path] + high[path]) // 2].append(path)
        if not groups:
            break
        round_number += 1
        tasks = []
        for index, group_files in sorted(groups.items()):
            commit = commits[index]
            for chunk in batches(group_files, args.max_chars):
                tasks.append((index, commit, chunk))
        print(f"round {round_number}: dispatching {len(tasks)} worker run(s)")
        runs = []
        for index, commit, chunk in tasks:
            run_id = dispatch_worker(args.repo, args.ref, args.worker_workflow, commit, chunk)
            runs.append((run_id, index, commit, chunk))
            print(f"  dispatched {commit[:12]} / {len(chunk)} files -> run {run_id}")
        completed = wait_for_runs(args.repo, [run_id for run_id, _, _, _ in runs])
        for run_id, index, commit, chunk in runs:
            data = completed[run_id]
            if data.get("conclusion") != "success":
                raise SystemExit(
                    f"Worker run {run_id} for {commit} failed: {data.get('conclusion')} {data.get('url')}"
                )
            statuses = result_for_run(args.repo, run_id)
            for path in chunk:
                status = statuses.get(path)
                if status == "fail":
                    high[path] = index
                elif status == "pass":
                    low[path] = index
                else:
                    raise SystemExit(
                        f"Worker run {run_id} did not report {path} ({status!r})"
                    )

    by_commit = defaultdict(list)
    for path in files:
        by_commit[commits[high[path]]].append(path)

    lines = [
        "# Lost commit attribution",
        "",
        f"- Good: `{args.good}`",
        f"- Bad: `{args.bad}`",
        f"- Files: {len(files)}",
        "",
    ]
    for commit in commits:
        paths = sorted(by_commit.get(commit, []))
        if not paths:
            continue
        lines.append(f"## {commit_subject(commit)}")
        lines.append("")
        for path in paths:
            lines.append(f"- `{path}`")
        lines.append("")
    report = "\n".join(lines).rstrip() + "\n"
    print(report)
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(report, encoding="utf-8")


if __name__ == "__main__":
    main()
