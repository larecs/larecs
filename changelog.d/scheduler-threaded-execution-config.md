### Breaking changes

- Pass `execution_config=...` to `Scheduler` for scheduled runs or to
  `World.run` for a standalone threaded invocation. Batches created through
  the scheduler's accessor inherit its settings and accept a per-call override.
  ([#341](https://github.com/larecs/larecs/pull/341), [#349](https://github.com/larecs/larecs/pull/349))
