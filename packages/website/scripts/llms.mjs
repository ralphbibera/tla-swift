import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const base = "https://ralphbibera.github.io/tla-swift";
const { groups } = JSON.parse(readFileSync(join(root, "scripts/docs.json"), "utf8"));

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
    pages.push(`- [${page.title}](${base}/${page.slug}.md)${heading ? "" : " (Not written yet.)"}${summary ? `: ${summary.slice(0, 200)}` : ""}`);
  }
}

const text = `# TLA-swift

> Formally verify Swift code with TLA+. TLA-swift translates a subset of Swift into TLA+ and model checks it with a Swift reimplementation of TLC.

## Docs

Every page of the docs as Markdown.

${pages.join("\n")}
`;

writeFileSync(join(root, "llms.txt"), text);
writeFileSync(join(root, "docs/public/llms.txt"), text);
