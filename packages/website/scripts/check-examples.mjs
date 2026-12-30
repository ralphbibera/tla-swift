import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const docsDir = join(root, "docs");
const binary = resolve(process.env.TLA_BIN || join(root, "..", "..", ".build", "debug", "tla"));

const probe = spawnSync(binary, ["-h"], { encoding: "utf8" });
if (probe.error) {
  console.error(`cannot run tla binary at ${binary}: ${probe.error.message}`);
  console.error("set TLA_BIN to the built tla binary");
  process.exit(2);
}

const extensionFor = { swift: ".swift", tla: ".tla", properties: ".cfg", cfg: ".cfg" };
const languageFor = { ".swift": "swift", ".tla": "tla", ".cfg": "properties" };

function parseBlocks(markdown) {
  const lines = markdown.split("\n");
  const blocks = [];
  let prose = "";
  for (let i = 0; i < lines.length; i++) {
    const open = lines[i].match(/^```(\w*)\s*$/);
    if (!open) {
      prose += lines[i] + "\n";
      continue;
    }
    const body = [];
    i++;
    while (i < lines.length && !lines[i].startsWith("```")) {
      body.push(lines[i]);
      i++;
    }
    blocks.push({ lang: open[1], body: body.join("\n"), prose });
    prose = "";
  }
  return blocks;
}

function filenameFromProse(prose) {
  const names = [...prose.matchAll(/`([A-Za-z0-9_./-]+\.(?:swift|tla|cfg))`/g)].map((m) => m[1]);
  return names.length ? names[names.length - 1] : null;
}

function filenameFromCode(block) {
  if (block.lang === "swift") {
    const m = block.body.match(/^\s*\/\/\s*([A-Za-z0-9_.-]+\.swift)\s*$/m);
    if (m) return m[1];
  }
  if (block.lang === "tla") {
    const m = block.body.match(/^---- MODULE ([A-Za-z0-9_]+) ----/);
    if (m) return `${m[1]}.tla`;
  }
  return null;
}

function looksComplete(block) {
  if (block.lang === "swift") return /\bfunc\s+\w+/.test(block.body) && /\b(var|let)\s+\w+/.test(block.body);
  if (block.lang === "tla") return /^---- MODULE /m.test(block.body);
  if (block.lang === "properties" || block.lang === "cfg") return /^(INIT|NEXT|SPECIFICATION|CONSTANT)\b/m.test(block.body);
  return false;
}

function commandFromProse(prose) {
  const matches = [...prose.matchAll(/`((?:\.build\/debug\/)?tla\s[^`\s][^`]*)`/g)]
    .map((m) => m[1].trim())
    .filter((cmd) => !/^tla\s+tlapm$/.test(cmd));
  if (!matches.length) return null;
  return matches[matches.length - 1];
}

function normalize(text, tempDir) {
  return text
    .replaceAll(tempDir, "")
    .replace(/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/g, "<time>")
    .replace(/ at \(<time>\)/g, " at <time>")
    .replace(/in \d+(?:ms|s) at <time>/g, "in <time>")
    .replace(/File ".*\/([\w.+-]+\.tla)"/g, 'File "/path/to/$1"')
    .split("\n")
    .map((line) => line.trimEnd());
}

function isSubsequence(expected, actual) {
  let index = 0;
  for (const line of expected) {
    while (index < actual.length && actual[index] !== line) index++;
    if (index === actual.length) return false;
    index++;
  }
  return true;
}

function run(command, files) {
  const tempDir = mkdtempSync(join(tmpdir(), "tla-docs-"));
  try {
    for (const [name, content] of Object.entries(files)) {
      if (dirname(join(tempDir, name)) !== tempDir) continue;
      writeFileSync(join(tempDir, name), content.endsWith("\n") ? content : content + "\n");
    }
    const parts = command
      .split(/\s+/)
      .map((part) => part.replace(/^(["'])(.*)\1$/, "$2"))
      .map((part) => (part === ".build/debug/tla" || part === "tla" ? binary : part));
    const result = spawnSync(parts[0], parts.slice(1), { cwd: tempDir, encoding: "utf8", timeout: 60000 });
    return normalize(`${result.stdout || ""}${result.stderr || ""}`, tempDir);
  } finally {
    rmSync(tempDir, { recursive: true, force: true });
  }
}

function isRunnableCommand(line) {
  if (line.includes("<") || line.includes("[options]")) return false;
  return /^(\.build\/debug\/tla|tla)(\s+\S+)*$/.test(line);
}

let checked = 0;
let skipped = 0;
let failed = 0;
const docs = readdirSync(docsDir).filter((name) => name.endsWith(".md")).sort();

for (const file of docs) {
  const markdown = readFileSync(join(docsDir, file), "utf8");
  if (markdown.includes("Not written yet.")) continue;
  const blocks = parseBlocks(markdown);
  const env = {};
  let lastName = null;
  let unnamedSource = null;
  let pendingCommands = [];
  let example = 0;

  for (const block of blocks) {
    if (block.lang in extensionFor) {
      const explicit = filenameFromCode(block) || filenameFromProse(block.prose);
      const named = explicit && explicit.endsWith(extensionFor[block.lang]) ? explicit : null;
      if (!named && !looksComplete(block)) continue;
      if (named) {
        env[named] = block.body;
        lastName = named;
        unnamedSource = null;
      } else if (block.lang === "tla" || block.lang === "properties" || block.lang === "cfg") {
        const chosen = lastName || `Example${++example}${extensionFor[block.lang]}`;
        env[chosen] = block.body;
        lastName = chosen;
      } else {
        unnamedSource = block;
        lastName = `Example${++example}${extensionFor[block.lang]}`;
        env[lastName] = block.body;
      }
      continue;
    }
    if (block.lang === "shell") {
      pendingCommands = block.body
        .split("\n")
        .map((line) => line.trim())
        .filter((line) => line && !line.startsWith("#"))
        .filter(isRunnableCommand);
      continue;
    }
    if (block.lang !== "text") continue;
    const command = pendingCommands.shift() || commandFromProse(block.prose);
    const expected = block.body
      .split("\n")
      .map((line) => line.trimEnd())
      .filter((line) => line.trim() && line.trim() !== "...");
    if (!command || !expected.length) {
      skipped++;
      if (process.env.LIST_SKIPPED) console.log(`SKIP ${file}: ${expected[0] || "(empty)"}`);
      continue;
    }
    if (unnamedSource) {
      for (const part of command.split(/\s+/)) {
        const language = languageFor[part.slice(part.lastIndexOf("."))];
        if (language === unnamedSource.lang && !(part in env)) {
          delete env[lastName];
          env[part] = unnamedSource.body;
          lastName = part;
          unnamedSource = null;
          break;
        }
      }
    }
    const reported = expected[0].match(/^Error: ([A-Za-z0-9_.-]+\.swift):\d+:\d+/);
    if (reported && !(reported[1] in env)) {
      skipped++;
      if (process.env.LIST_SKIPPED) console.log(`SKIP ${file}: ${expected[0]}`);
      continue;
    }
    const normalizedCommand = command.replace(/`/g, "");
    const actual = run(normalizedCommand, env);
    const normalizedExpected = normalize(expected.join("\n"), "");
    checked++;
    if (!isSubsequence(normalizedExpected, actual)) {
      failed++;
      console.log(`FAIL ${file}: ${normalizedCommand}`);
      console.log("  missing lines:");
      for (const line of normalizedExpected) {
        if (!actual.includes(line)) console.log(`    - ${line}`);
      }
      console.log("  actual output:");
      for (const line of actual) console.log(`    | ${line}`);
      console.log("");
    }
  }
}

console.log(`checked ${checked} examples, ${failed} failed, ${skipped} output blocks skipped (no runnable source command)`);
process.exit(failed > 0 ? 1 : 0);
