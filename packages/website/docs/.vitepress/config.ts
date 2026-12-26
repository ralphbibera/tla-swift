import { defineConfig } from "vitepress";
import docs from "../../scripts/docs.json";

export default defineConfig({
  base: "/tla-swift/",
  title: "TLA-swift",
  description: "Formally verify Swift code with TLA+.",
  appearance: true,
  themeConfig: {
    nav: [
      { text: "Docs", link: "/introduction" },
      { text: "GitHub", link: "https://github.com/ralphbibera/tla-swift" }
    ],
    sidebar: docs.groups.map((group) => ({
      text: group.title,
      items: group.pages.map((page) => ({ text: page.title, link: `/${page.slug}` }))
    })),
    search: { provider: "local" },
    socialLinks: [{ icon: "github", link: "https://github.com/ralphbibera/tla-swift" }],
    footer: 'Adapted from <a href="https://github.com/aidenybai/tla-ts">the tla-ts documentation</a> by Aiden Bai.',
    docFooter: { prev: "Previous page", next: "Next page" },
    outline: { label: "On this page" }
  }
});
