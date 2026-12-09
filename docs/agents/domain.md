# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase. Larecs is a single-context repo.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root.
- **`docs/design/README.md`**: the design index. It lists every decision record with its status.
- **`docs/design/requirements.md`**: the current accepted ECS contract.
- **`docs/design/decisions/`**: the repo's ADRs. Read the records that touch the area you're about to work in. Treat `Accepted` records as binding, `Proposed` records as open, and `Superseded` or `Rejected` records as history; follow a superseded record to its replacement.

If a file doesn't exist, **proceed silently**. The `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) adds glossary terms and decisions lazily when they actually get resolved.

## File structure

```
/
├── GLOSSARY.md
├── docs/design/
│   ├── README.md              ← index of decisions with status
│   ├── requirements.md
│   ├── architecture.md
│   ├── decisions/
│   │   ├── 0001-locked-entity-selections.md
│   │   └── 0027-world-owned-execution-and-batches.md
│   └── research/              ← evidence, not accepted requirements
└── src/
```

## Recording decisions

New decisions are numbered files in `docs/design/decisions/` following the status, context, decision, rationale, consequences, and evidence convention in `docs/design/README.md`. Mark unaccepted ideas `Proposed`. When an accepted choice changes, add a superseding record, update the index and requirements, and keep the earlier record.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag decision conflicts

If your output contradicts an accepted decision record, surface it explicitly rather than silently overriding:

> _Contradicts decision 0023 (explicit execution backend), but worth reopening because…_
