---
name: larecs-docs
description: "Larecs documentation conventions for guide pages under docs/src, the README, API docstrings in src/larecs, figures, and docs navigation. Use with writing-docs when writing, restructuring, or reviewing any of them."
---

# Larecs docs

Apply the global `writing-docs` skill when it is installed; this skill adds
the Larecs specifics and stands alone without it. Use the `mojo-syntax` skill
for every Mojo snippet. The structure plan and known defects live in
`docs/documentation-review.md` (issue #220 and its sub-issues); check it
before adding or moving a page.

## Core rules

- Each page is one kind: tutorial, how-to guide, reference, or explanation.
  Move material of another kind to its own page and link it.
- How-to pages: task title, one paragraph on outcome and when to use it,
  minimal complete example, variations, failure behavior, next links.
- Show, then explain; the code the prose discusses is visible.
- Document what exists now. State each limit once, plainly, beside the
  feature. Make performance claims checkable or describe the cost model.
- Second person, present tense, active voice, short sentences; one term per
  concept.

## Navigation

| Section | Kind | Voice |
| --- | --- | --- |
| Start | Overview, install, tutorials | "you" |
| Guides | Task-oriented how-to pages | "you" |
| API | Generated from `mojo doc` | "you", or neutral |

The site has seven task guides: data model, systems and kernels, single entity,
structural changes, shared resources (including portable resources and shared
writes), execution backends (threaded, device, captures, and copy reuse), and
spatial locality. Extend one of them before adding a page. The Guides section
also publishes the development lifecycle guide,
`docs/src/guide/development_workflow.md`. Each guide states the
limits of its feature beside it; there are no curated reference or architecture
pages. Never label a page or section by audience. Other maintainer material lives
outside the site: `docs/benchmarks/` and `docs/documentation.md`.

## Running example: particles

`examples/particles/` holds the particle simulation, one complete program per
stage; `movement.mojo` is the first stage, taught by
`docs/src/start/first_simulation.md`. Later pages reuse its types, field
names, and system names verbatim (`Position.x/y`, `Velocity.dx/dy`,
`Time.delta`, `move`, `Move`) and add one feature per stage, such as entity
creation and removal, configuration resources, threaded or device execution,
or spatial clustering. Other domains appear only where particles cannot
express the feature, and the page says why.

## Compiled examples

Every visible snippet compiles and runs.

- Tutorial and guide examples live in checked programs under `examples/`.
  Mark excerpts with `# region NAME` / `# endregion NAME` and show them with
  `{{< example file="particles/movement.mojo" region="kernel" >}}`; offer the
  whole program with `full=true`. Add `mark="11:Once per invocation;13-16:Once
  per entity"` to label line ranges of an excerpt, counted from the excerpt's
  first line. A missing file or region fails the documentation
  build. `scripts/run_doctests.sh` compiles and runs every program in
  `examples/particles/`; add new example directories there.
- Short standalone snippets may stay inline as labelled doctest blocks
  (`{doctest="<label>" global=true}` with a complete `def main() raises:`).
  Mogo-tester 3 reads source fences and wraps non-global blocks in
  `def main() raises:`; a label must
  not mix a global `main` with non-global blocks. Use `hide=true` only for imports.
- Show every type, filter, kernel, and system before the prose explains it.
- Assert the outcome the prose claims with `std.testing` (`assert_equal`,
  `assert_almost_equal`, `assert_raises`).
- API docstrings use the canonical public path (`world.storage.add_entity`,
  not `world.add_entity`). Show call forms as inline code and link the
  tutorial or guide for a complete program. Every extracted doctest runs;
  there is no skip list. Doctests run from source with `pixi run doctest`;
  they do not require generated files under `docs/test/`.

Verify with `pixi run verify-docs`. The pipeline uses `mojo doc` and
Astro/Starlight. The content loader in
`docs/site/src/pipeline/loader.mjs` reads source and compiler JSON directly;
page rendering, type links, excerpts, and declaration layout use JavaScript.
Both build commands
compile and execute every source-derived program before rendering. Check the
rendered HTML under `docs/site/public/`. `DOCS_BASE_URL` selects a development,
release, or PR preview prefix; preserve it in every internal link.

## Reader review

Read the page as a new caller after verifying its code. Distinguish the
simulation's particles from ECS entities, use the public `ComponentType` and
`ResourceType` constraints, and explain only language syntax needed for the
next action. Link language concepts to Mojo's manual. Installation starts with
the published package and distinguishes its API from the development checkout.

A compiling example proves syntax and asserted behavior; it does not prove the
prose teaches the right concept. Check each explanation against the visible
code and the broader ECS contract. Apply a human finding to related pages and
examples, then review adjacent concepts independently. Preserve existing human
edits unless the finding requires changing them.

## Pages, links, and figures

- Pages live in `docs/src/<section>/` with TOML front matter
  (`type = "docs"`, `title`, `weight`). Titles name the task.
- Link API symbols with `{{< api HostStorage.query query >}}` at first mention
  per page. Link other pages by their built-site path and check heading anchors
  against the generated IDs. Methods with overloads get `#name-0`, `#name-1`.
- Published pages cannot reach `docs/adr/*.md` by relative path; link the
  GitHub file URL.
- Terms follow `GLOSSARY.md`; add new terms there in the same change.
- Wrap every visible code block, including `full=true` programs and shell
  commands, in a numbered listing, and refer to each one from the prose.
  Number every content table the same way, including failure and
  troubleshooting tables; only navigation tables such as the Guides index
  stay unnumbered.
- Number a code block or table by wrapping it in
  `:::listing[Caption]{#lst-name}` or `:::table[Caption]{#tbl-name}` and
  closing with `:::`. The caption is Markdown and renders below as
  "Listing N." or "Table N.". Refer to it with an empty link, `[](#lst-name)`,
  which renders as "Listing N"; do not write "the example below". Unknown
  ids, duplicate ids, and directives holding anything but one code block or
  table fail the build (`docs/site/src/pipeline/listings.mjs`).
- Figures are Typst/CeTZ sources in `docs/figures/` (adapted from the master
  thesis with current names such as physical store, partition, selection,
  kernel chunk). `pixi run figures` writes deterministic SVGs to
  `docs/site/static/images/`; reference them as `/images/<name>.svg`, with alt
  text describing what the figure shows and an italic caption naming what to
  notice. Commit source and SVG together.

## Contracts to check

Before stating behavior, confirm it in `src/larecs` and `test/`. These areas
drifted before: component and resource eligibility per execution target,
kernel invocation granularity (per physical store, selected range, or threaded
chunk), device transfers and copy reuse, synchronization bindings (standalone
primitives only), exports from the `larecs` root, and performance claims
(link the `docs/benchmarks/reports/` measurements with their environment).

## API docstrings

Follow the docstring template in
`docs/development.md#coding-standards`. The summary line and contract
render visibly. Each overload shows one readable declaration
(`docs/site/src/pipeline/content.mjs`). For
a primary method, the description covers common call forms, execution or invocation behavior,
access rules, empty or failure behavior, and how its overloads differ.

- Document `out` results under `Returns:`, not `Args:`.
- State raised errors with their conditions, reference invalidation after
  structural changes, and lock effects.
- The renderer resolves `[name]` cross references in prose and leaves inline
  code and fenced declarations literal. Use `api` directives on guide pages
  and module-relative references in docstrings; unknown symbols fail the build.
- Regenerate with `pixi run mojo doc -o docs/src/larecs.json src/larecs` and
  keep it free of warnings.
