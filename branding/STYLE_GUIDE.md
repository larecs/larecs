# Larecs brand style guide

Larecs is a performance-oriented, archetype-based entity component system (ECS) for Mojo. The half-larch mark pairs an L-shaped stem and foot with four branches on the same 36° slant.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="final/larecs-lockup-dark.svg">
  <img src="final/larecs-lockup.svg" width="276" alt="Larecs">
</picture>

## Logo

| Placement                                   | Asset                                                                                                                                                            |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| README, documentation cover, or slide title | Outlined lockup for [light](final/larecs-lockup.svg) or [dark](final/larecs-lockup-dark.svg) backgrounds                                                         |
| Icon at 33 px or larger                     | Four-branch icon for [light](final/larecs-icon.svg) or [dark](final/larecs-icon-dark.svg) backgrounds                                                            |
| Icon at 16–32 px                            | Three-branch compact icon for [light](final/larecs-icon-compact.svg) or [dark](final/larecs-icon-compact-dark.svg) backgrounds                                   |
| GitHub organization avatar                  | [Ivory](final/larecs-avatar.svg) or [deep forest](final/larecs-avatar-dark.svg) avatar, sized for a circular crop                                                |
| Browser tab                                 | [Theme-aware SVG favicon](final/favicon.svg) or [ICO fallback](final/favicon.ico)                                                                                |
| Single-colour placement                     | [Black](final/larecs-icon-black.svg), [white](final/larecs-icon-white.svg), [forest](final/larecs-icon-forest.svg), or [ivory](final/larecs-icon-ivory.svg) icon |

Use the lockup at 120 px wide or larger. In tighter placements, use the icon and supply the name in nearby text or an accessible label. Keep at least one stem width of clear space around the visible artwork. Measure the stem horizontally across its straight section and keep the padding in the supplied export.

Place the logo on a solid background. Use the supplied colour variants, preserve the proportions, and keep the artwork upright. Avoid gradients, outlines, shadows, and placing the logo across busy imagery.

Use SVG where supported. The [PNG exports](final/png/) include square icons from 16 to 512 px, avatars at 512 and 1024 px, and lockups 240 px tall. For a logo that identifies the project, use “Larecs” as its text alternative. If adjacent text already supplies the name, use an empty alt attribute.

## Colour

| Colour      | Hex       | Role                                                                             |
| ----------- | --------- | -------------------------------------------------------------------------------- |
| Deep forest | `#0B1712` | Dark background and dark-avatar field                                            |
| Forest      | `#1F5138` | Light-version stem, wordmark, and text on light backgrounds                      |
| Green       | `#4E8B58` | Light-version branches and graphic accents                                       |
| Light green | `#91C96B` | Dark-version branches and graphic accents                                        |
| Ivory       | `#F1E9D2` | Light-avatar field, dark-version stem and wordmark, and text on dark backgrounds |

Use forest text on ivory or white and ivory text on deep forest. Green has a contrast ratio of 3.36:1 on ivory, so reserve it for graphics and accents. Give diagram and chart categories labels, shapes, or line styles so readers can distinguish them by more than colour.

## Typography

The wordmark uses lowercase Inter at weight 500. Use the outlined lockup for distribution and the [editable lockup](final/larecs-lockup-editable.svg) for source layouts with Inter installed.

For branded material, use Inter 600 for headings and Inter 400 for body text. Use a monospace font for code, identifiers, commands, and output. Use sentence case for headings and match the host’s typography in documentation or applications with an established type system.

## Writing and visuals

- Write **Larecs** in prose and `larecs` for the package and import name. Expand “entity component system (ECS)” on first use for readers who may be unfamiliar with the term.
- Describe what callers can do and the conditions that matter. Name the API when it helps readers act. Qualify performance claims with the workload, hardware, and comparison baseline.
- Use diagrams for data layout, selection, and execution flows. Label the data and operations directly. Keep the same shape and label for the same concept across a set of diagrams.
- Use the larch as the project signature. Choose code, diagrams, and workload imagery to explain the library in context.
