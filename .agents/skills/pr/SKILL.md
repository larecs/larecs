---
name: pr
description: "Write pull requests: one semantic boundary, a title, and a Summary / Evidence / Merge Danger body. Use when opening a PR, editing a PR title or body, checking PR scope, or splitting mixed concerns into stacked PRs."
metadata:
  credits:
    skill: show-me
    author: Dex Horthy
    organisation: Humanlayer
    url: "https://github.com/humanlayer/skills/blob/main/plugins/show-me/skills/show-me/SKILL.md"
---

If the repository's `AGENTS.md` (or `CLAUDE.md`) has PR description rules, or `.github/pull_request_template.md` exists, follow them; they win over this skill.

## Write

1. Read what the PR changes: `gh pr diff N` (or `git diff BASE...HEAD`), the linked issues, and any decision records the diff adds or changes.
2. Establish [one semantic boundary](#one-semantic-boundary). Split mixed concerns into stacked branches, then apply the remaining steps to each layer.
3. Write the title: a concise summary in sentence case, such as "Add opt-in threaded host execution", not Conventional Commits form.
4. Write the body from the template below, then add one `Closes #N` line per resolved issue and, for a stacked layer, one `Depends on <full PR URL>` line for its immediate parent.
5. [Check before publishing](#check-before-publishing).
6. Apply with `gh pr create --title TITLE --body-file FILE` or `gh pr edit N --title TITLE --body-file FILE`.

## Template

```markdown
## Summary

<diagram, diff-sketch, or tree>

## Evidence

- **Before:** <screenshot/output/failing test run>
  **After:** <screenshot/output/passing test run>

## Merge Danger

**Human attention: N/5** — <reason>; <review target>

**Door:** <one-way or two-way>

<optional: description>

**Blast Radius:** <one-word description>

<optional: potential ramifications of merge>
```

## Sections

Skip all preambles and keep prose brief. Use the user's domain language from `GLOSSARY.md`.

### Summary

Pick the smallest view that makes the key point clear.

- Show logic or an algorithm as pseudocode:

```text
on(save)
  if content is unchanged
    return cached result
  write new content
  return fresh result
```

- Show runtime control flow as a call tree:

```text
submitForm
  createSession
    persistPrompt
    launchAgent
  navigateToSession
```

- Show UI structure as a component tree, including state and module boundaries that matter:

```text
<SessionPage> (apps/example/src/routes/session.tsx)
  useSessionEvents()
  <SessionToolbar>
    <RunSkillButton> (packages/ui)
```

- Show file responsibility or a broad refactor as a shallow file tree:

```text
src/
├── commands/       # parses user actions
├── sessions/       # owns session state
└── transport/      # sends API requests
```

- Show component interaction, control flow, or data flow with Mermaid:

```mermaid
sequenceDiagram
    participant User
    participant UI
    participant Daemon
    User->>UI: choose command
    UI->>Daemon: send expanded prompt
    Daemon-->>UI: stream result
```

- Use `diff` when the point is what changes and the surrounding shape already exists. Match the diff shape to the topic.

For a component change:

```diff
 <SessionPage>
   useSessionEvents()
   <SessionToolbar>
+    <RunSkillButton />
   <SessionTimeline>
+    <SkillResultCard />
```

For a file-layout change:

```diff
 src/
 ├── commands/
+│   └── show-me.ts       # expands the slash command
 ├── sessions/
-└── transport.ts
+└── transport/
+    ├── client.ts
+    └── stream.ts
```

For a call-tree or call-stack change:

```diff
 submitForm
   createSession
     persistPrompt
+    expandSkillMention
     launchAgent
-  navigateToSession
+  navigateToSession
+    subscribeToEvents
```

For a state or control-flow change:

```diff
 on(save)
-  write content
+  if content is unchanged
+    return cached result
+  write new content
+  invalidate cache
```

- Show the whole block when most of it is new, when omitted context would hide ownership or order, or when the user needs a copyable target shape:

```ts
function expandSkill(command: string): string {
  const skillName = command.slice(1);
  return `use the ${skillName} skill`;
}
```

#### Guidance

Place each visual next to the short text it supports. Keep only the calls, files, props, states, and boundaries needed to answer the user's current question or the options to resolve the current discussion point.

You may use one of these, you may use several, it is unlikely you will use all of them. Use your judgement and don't overwhelm the user.

### Evidence

Concrete evidence that the change works. Show a before and after.

Screenshots are S-tier - when the environment is set up for it and the change is visual.

Execution-based evidence is A-tier. Test results, console output. Show the exact test that now fails and passes, using pseudocode.

### Merge Danger

Describe whether it's a one-way or two-way door. You can walk back through two-way doors, but not one-way doors. A PR that is cheap to roll back is lower risk. Changes that involve destructive actions or hard-to-reverse decisions are one-way doors.

The blast radius is the potential impact or scope of the changes introduced by this PR. Consider all possibilities. Examples are layout shift, breakages for consumers, mobile responsiveness, etc.

#### Human attention

Rate the human review needed to trust the current diff as an integer from 0 to 5. These are ordered review categories, not defect probabilities or time estimates. Inspect affected callers, tests, and the evidence before rating.

| Rating | Required human attention | Typical case |
| --- | --- | --- |
| **0 — None** | No reading, approval, or manual testing. | A verified mechanical transformation within a previously approved change class, such as a formatter-only change. |
| **1 — Glance** | Skim the result and confirm intent or presentation. | A small editorial change with straightforward correctness. |
| **2 — Targeted review** | Inspect identified logic, relevant tests, and specific edge cases. | A local bug fix with a clear reproduction and bounded effects. |
| **3 — Normal review** | Review the complete implementation, tests, affected callers, and compatibility. | A feature or API extension that introduces behavior or interactions. |
| **4 — Deep review** | Validate design assumptions, cross-component effects, failure paths, and recovery; involve a specialist where needed. | A consequential authorization, concurrency, or migration change. |
| **5 — Full independent verification** | Re-establish requirements and independently revalidate every substantive change end to end. | A critical redesign whose correctness evidence is incomplete or rests on unverified assumptions. |

Use the highest level required anywhere in the PR, weighing failure consequences, scope, reversibility (the door), and remaining uncertainty. Rate the semantic change: line count, passing CI, or bot approval cannot establish a low rating. Lower a rating only when evidence resolves its specific risks, and reassess when the diff changes. Reserve 0 for verified, previously approved mechanical change classes, and state the verification basis in place of a review target. Missing context or evidence raises the rating. The rating does not override repository approval requirements.

Keep the rating to one sentence naming the reason and the concrete review target, plus any material verification gap that changes the human task.

## One semantic boundary

Each PR delivers one coherent behavior change, fix, or refactor that can be reviewed as a unit against its base. Keep the tests, documentation, and caller migrations required for that concern together. Changes with independent reasons to accept or reject them belong in separate PRs, even when they touch the same files or issue: an unrelated cleanup and a bug fix are two PRs; the bug fix and its regression test are one.

When a branch contains multiple concerns:

1. Partition every change by concern, including separate hunks within a file or commit. A fix for a defect that another concern introduces belongs to that concern's layer, with its regression test. Preserve the original work while constructing the split.
2. Create one branch per concern, prerequisites first. Branch the bottom layer from the target branch and each later layer from the one below.
3. Verify each layer builds and passes checks appropriate to its change. The split is complete when every original change is accounted for and each PR's diff against its own base contains only its concern; separate commits in one PR do not count.
4. Create one PR per branch, bottom to top, targeting that branch's base. Give each layer its own title, body, and rating from that layer's diff, close only the issues that layer resolves, and add the `Depends on` line to every layer except the bottom.
5. Keep branch ancestry and PR bases aligned as lower layers merge. Fix a defect found in an open layer on that layer's branch, then rebase the layers above onto it.

GitHub manages PRs whose bases chain as a stack and refuses base changes for them. To drop, fold, or reorder layers, run `gh stack unstack STACK_NUMBER`, retarget and push the branches, then relink the open PRs bottom to top with `gh stack link PR...` (extension `github/gh-stack`).

## Check before publishing

Keep the Evidence section, the human-attention line, `Closes` lines, and the `Depends on` line. Remove anything else that matches these:

- Benchmarks (timings, speedups, memory figures, result tables), unless the developer asked for them.
- Metadata: "Stacked on", "based on", "review against", branch names, commit SHAs, commit counts, "To review, start with".
- Status: CI runs, Greptile/CodeRabbit/other bot results, approval or mergeability.
- History and future: "originally", renumbering, "follow-up", "remains on the roadmap", "not in this PR".
- Other projects, local filesystem paths, and AI attribution such as "Generated with Claude Code".
