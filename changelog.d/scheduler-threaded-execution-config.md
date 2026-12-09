### Breaking changes

- Migrate `World(execution_config=config)` to `Scheduler(execution_config=config)`
  for scheduled runs or pass `execution_config=config` to `World.run` for each
  standalone threaded invocation. Batches created through
  the scheduler's accessor inherit its settings and accept a per-call override.
  ([#341](https://github.com/larecs/larecs/pull/341), [#349](https://github.com/larecs/larecs/pull/349))
