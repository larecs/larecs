# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase. Larecs is a single-context repo.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root.
- **`docs/adr/README.md`**: the decision index. It lists every record with its status and defines the record format.
- **`docs/requirements.md`**: the current accepted ECS contract.
- **`docs/adr/`**: the numbered decision records. Read the records that touch the area you're about to work in. Treat `accepted` records as binding, `proposed` records as open, and `superseded` or `rejected` records as history; follow a superseded record to its replacement.

If a file doesn't exist, **proceed silently**. The `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) adds glossary terms and decisions lazily when they actually get resolved.

## File structure

```
/
├── GLOSSARY.md
├── docs/
│   ├── requirements.md        ← accepted ECS contract
│   ├── architecture.md        ← component map and execution terminology
│   ├── adr/
│   │   ├── README.md          ← decision index, format, and lifecycle
│   │   ├── 0001-locked-entity-selections.md
│   │   └── 0027-world-owned-execution-and-batches.md
│   └── research/              ← evidence, not accepted requirements
└── src/
```

## Recording decisions

Follow the format in `docs/adr/README.md`, not the generic ADR template: YAML front matter with `id`, `title`, and `status`, then Context, Decision, Rationale, Consequences, and Evidence. Mark unaccepted ideas `proposed`. When an accepted choice changes, add a superseding record, set the old record's status to `superseded by NNNN`, update the index and requirements, and keep the earlier record.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag decision conflicts

If your output contradicts an accepted decision record, surface it explicitly rather than silently overriding:

> _Contradicts decision 0023 (explicit execution backend), but worth reopening because…_
