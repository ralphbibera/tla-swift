import { existsSync, readFileSync } from "node:fs";
import { basename, join } from "node:path";
import { pathToFileURL } from "node:url";

const MOST_CHARACTERS = 65_000;
const MESSAGE_LIMITS = [4000, 500, 0];
const SECTION = /^Checking (?:(.*\.tla) with .*\.cfg|(.*\.swift)|(the rules about [^:]+): .*)$/;
const NAMED = [
  /^Error: (?:Invariant|Property|Action property) (.+) is violated(?: by the initial state:|\.)$/,
  /^Error: Temporal property (.+) was violated\.$/,
  /^Error: Temporal properties (.+) were violated\.$/,
];
const DEADLOCK = "Error: Deadlock reached.";
const UNNAMED = /^(?:TlaError: |Error: |Error Domain=)/;
const AFTER_FAILURE =
  /^(?:::error |[\d,]+ states generated|Finished |Progress|The number of states generated|Error: The error occurred when TLC was evaluating)/;
const NOT_COVERED = "NOT COVERED by this result: ";
const LISTS = [
  { prefix: "rules: ", lost: "No longer a rule", added: "New rule" },
  { prefix: "actions: ", lost: "No longer called", added: "Newly called" },
  { prefix: "state: ", lost: "No longer part of the state", added: "New state" },
];

const plural = (count, noun) => `${count} ${noun}${count === 1 ? "" : "s"}`;

const splitList = (text) =>
  text === undefined || text.startsWith("none, ") ? [] : text.split(/, (?![^(<]*[)>])/);

const getNames = (line) => {
  if (line === DEADLOCK) return ["Deadlock"];
  const name = NAMED.map((pattern) => pattern.exec(line)?.[1]).find((found) => found !== undefined);
  return name?.split(/, (?:and )?| and /) ?? [];
};

const getFailures = (lines, status) => {
  const failures = new Map();
  const readMessage = (start) => {
    const rest = lines.slice(start + 1);
    const end = rest.findIndex((line) => AFTER_FAILURE.test(line) || getNames(line).length > 0);
    return [lines[start], ...(end === -1 ? rest : rest.slice(0, end))].join("\n").trim();
  };
  lines.forEach((line, index) => {
    for (const name of getNames(line)) {
      if (!failures.has(name)) failures.set(name, { key: name, name, message: readMessage(index) });
    }
  });
  if (failures.size > 0) return [...failures.values()];
  const start = lines.findIndex((line) => UNNAMED.test(line));
  const message =
    readMessage(Math.max(start, 0)) || `tla stopped with exit status ${status} and printed nothing.`;
  const key = message.split("\n").slice(0, 2).join("\n").replace(/:\d+(?::\d+)?/g, "");
  return [{ key, name: undefined, message }];
};

const getCoverage = (lines) => {
  const start = lines.findIndex((line) => line.startsWith("state: "));
  if (start === -1) return undefined;
  const end = lines.findIndex((line, index) => index > start && line.startsWith("Starting... "));
  const notes = lines.slice(start, end === -1 ? undefined : end);
  const isListed = (note) => LISTS.some((list) => note.startsWith(list.prefix));
  return {
    lists: LISTS.map(({ prefix }) =>
      splitList(notes.find((note) => note.startsWith(prefix))?.slice(prefix.length)),
    ),
    // A search that starts again with fewer values names them later.
    gaps: lines
      .filter((note) => note.startsWith(NOT_COVERED))
      .map((note) => note.slice(NOT_COVERED.length)),
    notes: notes.filter(
      (note) => !isListed(note) && !note.startsWith(NOT_COVERED) && !note.startsWith("search: "),
    ),
    search: lines.findLast((line) => line.startsWith("search: ")) ?? "",
  };
};

const readRun = (directory, side) => {
  const read = (suffix) => {
    const path = join(directory, `${side}.${suffix}`);
    return existsSync(path) ? readFileSync(path, "utf8").replace(/\r\n?/g, "\n") : "";
  };
  const status = Number(read("status"));
  const parts = [];
  for (const line of read("txt").split("\n")) {
    const heading = SECTION.exec(line);
    const last = parts.at(-1);
    if (heading?.[3] !== undefined) {
      // A file with rules about several states has a check for each.
      const source = last?.source ?? (last?.isState ? undefined : last?.file);
      if (last?.lines.every((text) => text === "")) parts.pop();
      const file = source === undefined ? heading[3] : `${source}, ${heading[3]}`;
      parts.push({ file, source, isState: true, lines: [] });
    } else if (heading !== null || last === undefined) {
      parts.push({ file: heading?.[1] ?? heading?.[2], lines: [] });
    }
    if (heading === null) parts.at(-1).lines.push(line);
  }
  const isEmpty = parts.every((part) => part.lines.every((line) => line === ""));
  const isSpec = (part) =>
    part.file?.endsWith(".tla") ?? part.lines.some((line) => /^Parsing file .*\.tla$/.test(line));
  const swiftCount = parts.filter((part) => !isSpec(part)).length;
  const reported = parts.filter((part) => part.lines.some((line) => UNNAMED.test(line)));
  // With -continue, tla can print a violation and still exit with status 0.
  const violated = parts.filter((part) => part.lines.some((line) => getNames(line).length > 0));
  const failed = status === 0 ? violated : reported.length > 0 ? reported : [parts.at(-1)];
  const seen = new Map();
  const sections = parts.map((part) => {
    const parsed = part.lines.find((line) => /^Parsing file .*\.tla$/.test(line));
    const file = part.file ?? (parsed === undefined ? undefined : basename(parsed));
    const name = !isSpec(part) && swiftCount === 1 ? "Swift files" : (file ?? "Swift files");
    const count = (seen.get(name) ?? 0) + 1;
    seen.set(name, count);
    const didFail = failed.includes(part);
    return {
      name: count === 1 ? name : `${name} (${count})`,
      isSpec: isSpec(part),
      failures: didFail ? getFailures(part.lines, status) : [],
      coverage: getCoverage(part.lines),
      wasSearched:
        !didFail ||
        part.lines.some((line) => line.startsWith("Finished computing initial states")) ||
        part.lines.some((line) => getNames(line).length > 0),
    };
  });
  return {
    status,
    missing: read("missing").split("\n").filter(Boolean),
    sections: isEmpty && status === 0 ? [] : sections,
  };
};

const getSearchReach = (search) => {
  if (search.startsWith("search: all reachable states")) return Infinity;
  return Number(/up to (\d+) calls/.exec(search)?.[1] ?? 0);
};

const getLost = (before, after) => before.filter((item) => !after.includes(item));

const compareCoverage = (base, head, failed) => {
  const worse = [];
  const other = [];
  LISTS.forEach((list, index) => {
    for (const item of getLost(base.lists[index], head.lists[index])) {
      const didFail = list.prefix === "rules: " && failed.includes(item);
      worse.push({ label: list.lost, text: item, note: didFail ? "It fails on the base." : "" });
    }
    for (const item of getLost(head.lists[index], base.lists[index])) {
      other.push({ label: list.added, text: item });
    }
  });
  for (const text of getLost(head.gaps, base.gaps)) worse.push({ label: "Not covered", text });
  for (const text of getLost(base.gaps, head.gaps)) {
    other.push({ label: "No longer listed as not covered", text });
  }
  if (base.search !== head.search) {
    const isWorse = getSearchReach(head.search) < getSearchReach(base.search);
    (isWorse ? worse : other).push({
      label: isWorse ? "Smaller search" : "Search",
      text: head.search.replace("search: ", ""),
      before: base.search.replace("search: ", ""),
    });
  }
  for (const text of getLost(head.notes, base.notes)) other.push({ label: "New note", text });
  for (const text of getLost(base.notes, head.notes)) other.push({ label: "Note gone", text });
  return { worse, other };
};

const compareRuns = (base, head) => {
  const result = { new: [], remaining: [], unknown: [], fixed: [], worse: [], other: [], gaps: [] };
  const isShared = base.sections.length <= 1 && head.sections.length <= 1;
  const unchecked = [];
  for (const section of head.sections) {
    const before = base.sections.find((found) => found.name === section.name);
    const place = isShared ? undefined : section.name;
    const add = (kind, items) => result[kind].push(...items.map((item) => ({ ...item, place })));
    const isIn = (failures) => (failure) => failures.some((found) => found.key === failure.key);
    const old = before?.failures ?? [];
    const didStopEarlier = before?.wasSearched === true && old.length > 0;
    add("remaining", section.failures.filter(isIn(old)));
    add(
      "new",
      section.failures
        .filter((failure) => !isIn(old)(failure))
        .map((failure) => ({
          ...failure,
          note: didStopEarlier
            ? "The base stopped at another failure, so this one may not be new."
            : "",
        })),
    );
    const gone = old.filter((failure) => !isIn(section.failures)(failure));
    if (before !== undefined && !before.wasSearched) {
      unchecked.push(...gone.map((failure) => ({ ...failure, place })));
    } else {
      const rules = section.coverage?.lists[0];
      const kept = gone.filter(
        (failure) =>
          failure.name === undefined ||
          failure.name === "Deadlock" ||
          rules === undefined ||
          rules.includes(failure.name),
      );
      const note = section.isSpec
        ? "A TLA+ run doesn't list its rules, so check that the .cfg file still names it."
        : "";
      add(
        section.failures.length > 0 ? "unknown" : "fixed",
        kept.map((failure) => ({ ...failure, note: section.failures.length > 0 ? "" : note })),
      );
    }
    if (section.coverage === undefined) continue;
    if (before?.coverage === undefined) {
      add("gaps", section.coverage.gaps.map((text) => ({ label: "Not covered", text })));
      continue;
    }
    const names = old.map((failure) => failure.name);
    const coverage = compareCoverage(before.coverage, section.coverage, names);
    add("worse", coverage.worse);
    add("other", coverage.other);
  }
  for (const section of base.sections) {
    if (head.sections.some((found) => found.name === section.name)) continue;
    const note = section.failures.length > 0 ? "It fails on the base." : "";
    result.worse.push({ label: "No longer checked", text: section.name, note });
  }
  return { ...result, unchecked };
};

const getFence = (text, least) =>
  "`".repeat(Math.max(least, ...[...text.matchAll(/`+/g)].map((run) => run[0].length + 1)));

const getCode = (text) => {
  const line = text.replace(/\s+/g, " ");
  const fence = getFence(line, 1);
  return fence.length === 1 ? `\`${line}\`` : `${fence} ${line} ${fence}`;
};

const getBlock = (text, limit) => {
  if (limit === 0) return "";
  const characters = [...text];
  const shown =
    characters.length > limit
      ? `${characters.slice(0, limit).join("")}\n... The job log has the rest.`
      : text;
  const fence = getFence(shown, 3);
  return `\n\n${[`${fence}text`, ...shown.split("\n"), fence].map((line) => (line === "" ? "" : `  ${line}`)).join("\n")}`;
};

const getPlace = (place) => (place === undefined ? "" : ` in ${getCode(place)}`);

const writeFailures = (failures, limit) =>
  failures.map((failure) => {
    const [first, second] = failure.message.split("\n");
    const title = failure.name ?? (first.endsWith(":") && second ? second : first);
    const note = failure.note ? `. ${failure.note}` : "";
    return `- ${getCode(title)}${getPlace(failure.place)}${note}${getBlock(failure.message, limit)}`;
  });

const writeCoverage = (items) => {
  const lines = items.map((item) => {
    const before = item.before === undefined ? "" : `, was ${getCode(item.before)}`;
    const note = item.note ? `. ${item.note}` : "";
    return `- ${item.label}${getPlace(item.place)}: ${getCode(item.text)}${before}${note}`;
  });
  return lines.length === 0 ? [] : [lines.join("\n")];
};

const writeSection = (heading, items) =>
  items.length === 0 ? [] : [`#### ${heading}`, ...items];

export const getComment = (directory, name) => {
  const base = readRun(directory, "base");
  const head = readRun(directory, "head");
  const found = compareRuns(base, head);
  const count = found.new.length + found.remaining.length;
  const verdict = [
    head.status === 0 && count === 0
      ? "Everything passes on this pull request's head."
      : `${plural(count, "check")} ${count === 1 ? "fails" : "fail"} on this pull request's head, with exit status ${head.status}.`,
    ...(found.worse.length > 0 ? ["**It covers less than the base.**"] : []),
  ].join(" ");
  const didCheckHead = head.sections.every((section) => section.wasSearched);
  const marker = `<!-- tla-swift${name === "" ? "" : ` ${encodeURIComponent(name)}`} -->`;
  const title = name === "" ? "### tla-swift" : `### tla-swift: ${getCode(name)}`;
  const write = (limit) =>
    [
      marker,
      title,
      verdict,
      ...(didCheckHead
        ? []
        : ["The head stopped before the search, so its coverage isn't compared with the base."]),
      ...(base.missing.length > 0
        ? [`Not on the base: ${base.missing.map(getCode).join(", ")}.`]
        : []),
      ...(found.unchecked.length > 0
        ? [
            "The base could not be checked, so every failure on the head counts as new:",
            ...writeFailures(found.unchecked, limit),
          ]
        : []),
      ...writeSection("New failures", writeFailures(found.new, limit)),
      ...writeSection("Still failing", writeFailures(found.remaining, limit)),
      ...writeSection(
        "Not known",
        found.unknown.length === 0
          ? []
          : [
              "These fail on the base. The head stopped at another failure first.",
              ...writeFailures(found.unknown, limit),
            ],
      ),
      ...writeSection("Fixed", writeFailures(found.fixed, limit)),
      ...writeSection("Coverage that got worse", writeCoverage(found.worse)),
      ...writeSection("Other coverage changes", writeCoverage(found.other)),
      ...writeSection("Not covered on the head", writeCoverage(found.gaps)),
    ].join("\n\n");
  const comment = MESSAGE_LIMITS.map(write).find((text) => text.length <= MOST_CHARACTERS);
  return comment ?? [marker, title, verdict, "The details are too long for a comment."].join("\n\n");
};

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  console.log(getComment(process.argv[2], process.env.COMMENT_NAME ?? ""));
}
