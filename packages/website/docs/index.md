---
layout: home
hero:
  name: TLA-swift
  text: Formally verify Swift code with TLA+
  tagline: A model checker, proof manager, and Swift source translator written in Swift. No Java, no separate specification file.
  image:
    light: /logo-light.svg
    dark: /logo-dark.svg
    alt: TLA-swift
  actions:
    - theme: brand
      text: Check your first file
      link: /quickstart
    - theme: alt
      text: Introduction
      link: /introduction
features:
  - title: Swift-native verification
    details: Translate top-level state, actions, structs, enums, classes, actors, async/await, and invariants directly from Swift without maintaining a separate spec.
  - title: Zero-JVM TLC engine
    details: Passes all 72,885 recorded TLC conformance checks with an unboxed typed tier and multi-worker parallel search (-workers N).
  - title: In-process TLAPM and tla same
    details: Run proof obligations with installed provers (Z3, Zenon, Isabelle, LS4) and prove equivalence between two Swift functions.
  - title: Coding-agent ready
    details: Ships with llms.txt, Markdown mirrors for every page, and a reusable skill for inspecting traces and invariants.
---
