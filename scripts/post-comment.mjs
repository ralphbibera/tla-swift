import { readFileSync } from "node:fs";

const PAGE_SIZE = 100;
const { GH_TOKEN, GITHUB_API_URL, GITHUB_REPOSITORY, PULL } = process.env;
const body = readFileSync(process.argv[2], "utf8");
const marker = body.split("\n")[0];

const request = async (path, method = "GET", content = undefined) => {
  const response = await fetch(`${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/issues/${path}`, {
    method,
    headers: {
      accept: "application/vnd.github+json",
      authorization: `Bearer ${GH_TOKEN}`,
      "user-agent": "tla-swift-action",
    },
    body: content === undefined ? undefined : JSON.stringify(content),
  });
  if (!response.ok) {
    throw new Error(`GitHub answered ${method} with ${response.status}: ${await response.text()}`);
  }
  return response.json();
};

const findComment = async () => {
  for (let page = 1; ; page++) {
    const comments = await request(`${PULL}/comments?per_page=${PAGE_SIZE}&page=${page}`);
    const found = comments.find(
      (comment) =>
        comment.performed_via_github_app?.slug === "github-actions" &&
        comment.body.startsWith(`${marker}\n`),
    );
    if (found !== undefined || comments.length < PAGE_SIZE) return found;
  }
};

const comment = await findComment();
if (comment === undefined) await request(`${PULL}/comments`, "POST", { body });
else await request(`comments/${comment.id}`, "PATCH", { body });
