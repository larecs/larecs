# Triage Labels

The skills speak in terms of five canonical triage roles. This file maps those roles to the actual label strings used in this repo's issue tracker.

| Label in mattpocock/skills | Label in our tracker | Meaning                                  |
| -------------------------- | -------------------- | ---------------------------------------- |
| `needs-triage`             | `needs-triage`       | Maintainer needs to evaluate this issue  |
| `needs-info`               | `needs-info`         | Waiting on reporter for more information |
| `ready-for-agent`          | `ready-for-agent`    | Fully specified, ready for an AFK agent  |
| `ready-for-human`          | `ready-for-human`    | Requires human implementation            |
| `wontfix`                  | `wontfix`            | Will not be actioned                     |

Category roles:

| Role in mattpocock/skills | Label in our tracker | Meaning                             |
| ------------------------- | -------------------- | ----------------------------------- |
| `bug`                     | `bug`                | Something is broken                 |
| `enhancement`             | `enhancement`        | New feature or improvement          |

`documentation`, `refactor`, `ergonomics`, and `optimization` remain descriptive labels alongside the category. Parent issues carry a category but no state; their sub-issues carry the state.

When a skill mentions a role (e.g. "apply the AFK-ready triage label"), use the corresponding label string from this table.

Edit the "Label in our tracker" column to match whatever vocabulary you actually use.
