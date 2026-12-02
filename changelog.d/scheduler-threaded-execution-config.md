### Breaking changes

- Pass `execution_config=...` to `Scheduler` or to a standalone
  `SystemContext`. `World` no longer accepts the argument or exposes
  `execution_config()`. Selections inherit the settings from their context.
