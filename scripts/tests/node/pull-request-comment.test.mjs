import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import {
  copyFileSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { getComment } from "../../pull-request-comment.mjs";

const recordings = fileURLToPath(new URL("../pull-request-comment", import.meta.url));
const post = fileURLToPath(new URL("../../post-comment.mjs", import.meta.url));

const makeFolder = (context) => {
  const folder = mkdtempSync(join(tmpdir(), "tla-comment-"));
  context.after(() => rmSync(folder, { recursive: true }));
  return folder;
};

const swapSides = (folder, name) => {
  for (const suffix of ["txt", "status"]) {
    copyFileSync(join(recordings, name, `base.${suffix}`), join(folder, `head.${suffix}`));
    copyFileSync(join(recordings, name, `head.${suffix}`), join(folder, `base.${suffix}`));
  }
};

for (const name of readdirSync(recordings)) {
  test(`writes the comment for ${name}`, () => {
    const expected = readFileSync(join(recordings, name, "comment.md"), "utf8");
    assert.equal(`${getComment(join(recordings, name), "")}\n`, expected);
  });
}

test("reports a gap that closes without calling it worse", (context) => {
  const folder = makeFolder(context);
  swapSides(folder, "coverage-changed");
  const comment = getComment(folder, "");
  assert.match(comment, /- New rule: `isNotNegative`/);
  assert.match(comment, /- No longer listed as not covered: `code outside that sets items directly`/);
  assert.doesNotMatch(comment, /got worse|covers less/);
});

test("compares the search and the gaps of a run that started again", (context) => {
  const folder = makeFolder(context);
  const before = "search: all reachable states, or every order of up to 6 calls if there are more than 10000";
  const again = "search: global search exceeded 10000 distinct states, checking up to 6 calls";
  const gap = "NOT COVERED by this result: other values of set(_:), tried with only 3 samples of Row";
  const start = `state: n\nactions: set(_:)\nrules: ok\n${before}\nStarting... (now)\n`;
  const end = "Model checking completed. No error has been found.\n";
  for (const side of ["base", "head"]) writeFileSync(join(folder, `${side}.status`), "0\n");
  writeFileSync(join(folder, "base.txt"), start + end);
  writeFileSync(join(folder, "head.txt"), `${start}${gap}\n${again}\n${end}`);
  assert.match(getComment(folder, ""), /Smaller search/);
  assert.match(getComment(folder, ""), /other values of set\(_:\)/);
});

test("compares each check of a file with rules about several states", (context) => {
  const folder = makeFolder(context);
  const check = (type, action, end) =>
    `Checking the rules about ${type}: ok${type}\nstate: ${type}\nactions: ${action}\nrules: ok${type}\nsearch: every order of up to 6 calls\nStarting... (now)\nFinished computing initial states: 1 distinct state generated at now.\n${end}\n`;
  const pass = "Model checking completed. No error has been found.";
  const cart = check("Cart", "Cart.add(_:), Cart.drop()", pass);
  writeFileSync(join(folder, "base.txt"), `${cart}\n${check("Till", "Till.pay()", pass)}`);
  writeFileSync(
    join(folder, "head.txt"),
    `${check("Cart", "Cart.add(_:)", pass)}\n${check("Till", "Till.pay()", "Error: Invariant okTill is violated.")}`,
  );
  writeFileSync(join(folder, "base.status"), "0\n");
  writeFileSync(join(folder, "head.status"), "12\n");
  const comment = getComment(folder, "");
  assert.match(comment, /okTill/);
  assert.match(comment, /`okTill` in `the rules about Till`/);
  assert.match(comment, /No longer called in `the rules about Cart`: `Cart\.drop\(\)`/);
});

test("never calls a failure fixed when the head can't be checked", (context) => {
  const folder = makeFolder(context);
  swapSides(folder, "base-not-compiled");
  const comment = getComment(folder, "");
  assert.match(comment, /The head stopped before the search/);
  assert.match(comment, /#### Not known\n\n.*\n\n- `stockIsNotNegative`/);
  assert.doesNotMatch(comment, /#### Fixed|got worse/);
});

test("asks to check the .cfg file when a TLA+ failure goes away", (context) => {
  const folder = makeFolder(context);
  swapSides(folder, "two-specs");
  assert.match(getComment(folder, ""), /#### Fixed\n\n- `Small` in `Two.tla`. .* \.cfg file/);
});

test("reports a violation that tla printed before it exited with status 0", (context) => {
  const folder = makeFolder(context);
  const run = fileURLToPath(new URL("../statechart/retried", import.meta.url));
  copyFileSync(join(run, "output.txt"), join(folder, "head.txt"));
  copyFileSync(join(run, "status"), join(folder, "head.status"));
  const comment = getComment(folder, "");
  assert.match(comment, /1 check fails on this pull request's head, with exit status 0\./);
  assert.match(comment, /#### New failures\n\n- `isSmall`/);
});

test("reports a head that prints nothing", (context) => {
  const folder = makeFolder(context);
  writeFileSync(join(folder, "head.status"), "137\n");
  assert.match(getComment(folder, ""), /`tla stopped with exit status 137 and printed nothing\.`/);
});

test("keeps a comment within GitHub's limit", (context) => {
  const folder = makeFolder(context);
  const log = readFileSync(join(recordings, "new-failure/head.txt"), "utf8");
  const sections = Array.from({ length: 40 }, (_value, index) =>
    log
      .replace("TLC2", `Checking Shop${index}.swift\nTLC2`)
      .replace("State 1:", `${"x".repeat(5000)}\nState 1:`),
  );
  writeFileSync(join(folder, "head.txt"), sections.join("\n"));
  writeFileSync(join(folder, "head.status"), "12\n");
  const comment = getComment(folder, "");
  assert.ok(comment.length <= 65_000);
  assert.match(comment, /in `Shop39.swift`/);
  assert.match(comment, /The job log has the rest/);
});

test("creates one comment per name and updates it", async (context) => {
  const folder = makeFolder(context);
  const file = join(folder, "comment.md");
  const comments = Array.from({ length: 100 }, (_value, id) => ({
    id,
    body: "<!-- tla-swift -->\nA copy",
  }));
  const server = createServer(async (request, response) => {
    const url = new URL(request.url, "http://localhost");
    let answer = {};
    if (request.method === "GET") {
      const start = (Number(url.searchParams.get("page")) - 1) * 100;
      answer = comments.slice(start, start + 100);
    } else {
      const { body } = JSON.parse(Buffer.concat(await request.toArray()).toString());
      const app = { slug: "github-actions" };
      if (request.method === "POST") {
        comments.push({ id: comments.length, performed_via_github_app: app, body });
      } else comments[Number(url.pathname.split("/").at(-1))].body = body;
    }
    response.end(JSON.stringify(answer));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  context.after(() => server.close());
  const env = {
    ...process.env,
    GH_TOKEN: "token",
    GITHUB_API_URL: `http://127.0.0.1:${server.address().port}`,
    GITHUB_REPOSITORY: "owner/project",
    PULL: "7",
  };
  for (const [name, text] of [["", "first"], ["ios", "second"], ["", "third"]]) {
    const marker = getComment(join(recordings, "fixed-failure"), name).split("\n")[0];
    writeFileSync(file, `${marker}\n${text}`);
    await promisify(execFile)(process.execPath, [post, file], { env });
  }
  assert.deepEqual(
    comments.slice(100).map((comment) => comment.body),
    ["<!-- tla-swift -->\nthird", "<!-- tla-swift ios -->\nsecond"],
  );
});
