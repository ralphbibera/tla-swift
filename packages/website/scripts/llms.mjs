import { copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const repoRoot = join(root, "../..");
const base = "https://ralphbibera.github.io/tla-swift";
const { groups } = JSON.parse(readFileSync(join(root, "scripts/docs.json"), "utf8"));

function truncateSummary(text, limit = 200) {
  if (text.length <= limit) return text;
  const slice = text.slice(0, limit - 1);
  const sentenceEnd = Math.max(
    slice.lastIndexOf(". "),
    slice.lastIndexOf("! "),
    slice.lastIndexOf("? "),
  );
  if (sentenceEnd >= 60) return slice.slice(0, sentenceEnd + 1);
  const wordEnd = slice.lastIndexOf(" ");
  if (wordEnd > 0) return `${slice.slice(0, wordEnd).replace(/[,;:\s]+$/, "")}…`;
  return `${slice}…`;
}

const pages = [];
for (const group of groups) {
  for (const page of group.pages) {
    const path = join(root, "docs", `${page.slug}.md`);
    const body = existsSync(path) ? readFileSync(path, "utf8") : "";
    if (body) writeFileSync(join(root, "docs/public", `${page.slug}.md`), body);
    const heading = body.match(/^# (.+)$/m);
    const summary = body
      .split("\n")
      .map((line) => line.trim())
      .find((line) => line && !line.startsWith("#") && !line.startsWith("```") && !line.startsWith("---"));
    pages.push(`- [${page.title}](${base}/${page.slug}.md)${heading ? "" : " (Not written yet.)"}${summary ? `: ${truncateSummary(summary)}` : ""}`);
  }
}

const text = `# TLA-swift

> Formally verify Swift code with TLA+. TLA-swift translates a subset of Swift into TLA+ and model checks it with a Swift reimplementation of TLC.

## Skill

Install the TLA-swift skill before you do anything else. It tells you how to write rules, run the checker and report a failure.

\`\`\`shell
npx skills add ralphbibera/tla-swift --skill tla -y
\`\`\`

Then follow the skill. If the install fails, read [SKILL.md](https://raw.githubusercontent.com/ralphbibera/tla-swift/main/skills/tla/SKILL.md) and follow it.

## Install

Checking Swift code needs a Swift 6 toolchain with \`swiftc\` on PATH.

1. Prebuilt binary (macOS arm64, Linux x86_64, Linux arm64):
   \`curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh\`
2. Direct download: [GitHub Releases](https://github.com/ralphbibera/tla-swift/releases)
3. Build from source: \`git clone https://github.com/ralphbibera/tla-swift && cd tla-swift && swift build -c release\`
4. Run on app code: \`tla <file>.swift <rules>.swift\`, where the rules file holds \`/// @always\` functions that take the state and return \`Bool\`. See [Check your app code](${base}/app-code.md).
5. Other inputs: \`tla <file>.swift\`, \`tla <Spec>.tla\`, \`tla tlapm <file>\`

## Docs

Every page of the docs as Markdown.

${pages.join("\n")}
`;

copyFileSync(join(repoRoot, "install.sh"), join(root, "docs/public/install.sh"));
writeFileSync(join(root, "llms.txt"), text);
writeFileSync(join(root, "docs/public/llms.txt"), text);
