### Breaking changes

- Replace `SpatialClassifier` with `RowLayoutPolicy`, which computes its key with `row_layout_key(entity)` and declares a compile-time `mode` of type `RowLayoutMode`. `ORDERING` orders rows by key within the archetype's existing store; `GROUPING` keeps one growable store per cluster. Rename the trait, rename `classify` to `row_layout_key`, add `comptime mode = RowLayoutMode.ORDERING` to each policy, and use a policy with `comptime mode = RowLayoutMode.GROUPING` wherever you passed `partitioned=True`. Reusable policies can take the mode as a struct parameter that defaults to `ORDERING`. ([#369](https://github.com/larecs/larecs/pull/369))
- Rename `register_spatial_classifier` to `register_row_layout`, which reads the mode from the policy and no longer accepts `partitioned`. Rename `maintain_spatial` to `maintain_row_layout` on `World` and `WorldAccessor`, `invalidate_spatial` to `invalidate_row_layout` on `World` and `HostStorage`, and `mark_spatial_dirty` to `mark_row_layout_dirty` on `HostStorage`. The old names are removed. `select_cluster`, `grid_cell`, and `morton_key_3d` keep their names and behavior. ([#369](https://github.com/larecs/larecs/pull/369))

### Added

- Group rows by any component-derived key, such as a material ID, in addition to Morton-encoded grid cells. The row layout guide shows both. ([#369](https://github.com/larecs/larecs/pull/369))
