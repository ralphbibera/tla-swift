import { defineConfig } from "vitepress";
import docs from "../../scripts/docs.json";

export default defineConfig({
  base: "/tla-swift/",
  title: "TLA-swift",
  description: "Formally verify Swift code with TLA+.",
  appearance: true,
  head: [["link", { rel: "icon", type: "image/svg+xml", href: "/tla-swift/favicon.svg" }]],
  themeConfig: {
    logo: { light: "/logo-light.svg", dark: "/logo-dark.svg", alt: "TLA-swift" },
    nav: [
      { text: "Docs", link: "/introduction" },
      { text: "Releases", link: "https://github.com/ralphbibera/tla-swift/releases" },
      { text: "GitHub", link: "https://github.com/ralphbibera/tla-swift" }
    ],
    sidebar: docs.groups.map((group) => ({
      text: group.title,
      items: group.pages.map((page) => ({ text: page.title, link: `/${page.slug}` }))
    })),
    editLink: {
      pattern: "https://github.com/ralphbibera/tla-swift/edit/main/packages/website/docs/:path",
      text: "Edit this page on GitHub"
    },
    search: { provider: "local" },
    socialLinks: [{ icon: "github", link: "https://github.com/ralphbibera/tla-swift" }],
    footer: 'Adapted from <a href="https://github.com/aidenybai/tla-ts">the tla-ts documentation</a> by Aiden Bai.',
    docFooter: { prev: "Previous page", next: "Next page" },
    outline: { label: "On this page" }
  }
});
