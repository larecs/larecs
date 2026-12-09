### Breaking changes

- Replace `SpatialClassifier` with `RowLayoutPolicy`, which computes its key with `row_layout_key(entity)` and declares a compile-time `mode` of type `RowLayoutMode`. `REORDER` groups equal-key rows in the archetype's existing store; `PARTITION` keeps one growable store per cluster. Rename the trait, rename `classify` to `row_layout_key`, add `comptime mode = RowLayoutMode.REORDER` to each policy, and use a policy with `comptime mode = RowLayoutMode.PARTITION` wherever you passed `partitioned=True`. Reusable policies can take the mode as a struct parameter that defaults to `REORDER`. ([#355](https://github.com/larecs/larecs/issues/355))
- Rename `register_spatial_classifier` to `register_row_layout`, which reads the mode from the policy and no longer accepts `partitioned`. Rename `maintain_spatial`, `invalidate_spatial`, and `mark_spatial_dirty` to `maintain_row_layout`, `invalidate_row_layout`, and `mark_row_layout_dirty` on `World`, `WorldAccessor`, and `HostStorage`. The old names are removed. `select_cluster`, `grid_cell`, and `morton_key_3d` keep their names and behavior. ([#355](https://github.com/larecs/larecs/issues/355))

### Added

- Group rows by any component-derived key, such as a material ID, in addition to Morton-encoded grid cells. The row layout guide shows both. ([#355](https://github.com/larecs/larecs/issues/355))
