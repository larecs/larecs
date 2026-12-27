+++
type = "docs"
title = "Install Larecs"
weight = 1
aliases = ["/guide/installation/"]
+++

Install the published Larecs package into your own Pixi project. Larecs runs on
Linux x86-64 and macOS on Apple Silicon. The public API can change during the
1.0 beta. Use the version picker in the header to find the docs for the version
in your project's `pixi.lock`.

## Install the published package

Install [Pixi](https://pixi.sh/latest/installation/), then run the commands in
[](#lst-install-package).

:::listing[Create a Pixi project with the published package]{#lst-install-package}
```sh
pixi init my-simulation -c conda-forge -c https://repo.prefix.dev/max -c https://prefix.dev/tree-d
cd my-simulation
pixi add larecs
pixi run mojo --version
```
:::

The `tree-d` channel supplies Larecs and `mojo-tracy`; the package resolves
compatible Mojo, MAX, and tracing dependencies. Keep `pixi.lock` to reproduce
the environment. Mojo finds the installed package without a source include path.

Use the matching source checkout to run the tutorials.

<a id="install-the-locked-environment"></a>

## Run the development tutorials

Install [Pixi](https://pixi.sh/latest/installation/), then run the commands in
[](#lst-install-source).

:::listing[Clone the repository and run the first tutorial]{#lst-install-source}
```sh
git clone https://github.com/larecs/larecs.git
cd larecs
pixi install --locked
pixi run mojo --version
pixi run mojo run -I src examples/particles/movement.mojo
```
:::

The program prints `All particles reached their expected positions.` and fails
with an assertion error if a particle ends elsewhere. It runs on the host and
needs no accelerator. To reproduce a result later, keep the checkout revision
together with its `pixi.lock`.

Continue with [Your first simulation](../../start/first_simulation), which
explains this program.

## Use the source from your own project

Create a Pixi project next to your clone, add the same dependencies, and pass
the clone's `src` directory as an include path. Run [](#lst-source-project)
from the directory that contains `larecs/`.

:::listing[Use the source checkout from your own project]{#lst-source-project}
```sh
pixi init my-simulation -c conda-forge -c https://repo.prefix.dev/max -c https://prefix.dev/tree-d
cd my-simulation
pixi add "mojo>=1.1.0,<1.2.0" "max>=26.6.0,<26.7.0" "mojo-tracy>=2.0.0,<3"
cp ../larecs/examples/particles/movement.mojo main.mojo
pixi run mojo run -I ../larecs/src main.mojo
```
:::

`main.mojo` starts as a copy of the first simulation and prints the same line;
replace it with your own program. Your project resolves its own environment,
so keep its version ranges in line with Larecs's `pixi.toml` when you update
the clone. For completion and diagnostics in your editor, add `../larecs/src`
to the Mojo language server's include directories.

<a id="use-a-precompiled-package"></a>

## Build a package from source

Build the package with the toolchain your application uses, as in
[](#lst-precompile), from the repository root.

:::listing[Precompile the package and run a program with it]{#lst-precompile}
```sh
mkdir -p /tmp/larecs-package
pixi run mojo precompile src/larecs -o /tmp/larecs-package/larecs.mojoc
pixi run mojo run -I /tmp/larecs-package examples/particles/movement.mojo
```
:::

Copy `larecs.mojoc` to your project's include directory. Your application's
environment must provide compatible Mojo, MAX, and `mojo-tracy` builds from the
channels above. Rebuild the package after you change the toolchain or the
Larecs revision.

## Troubleshooting

[](#tbl-install-troubleshooting) lists common symptoms and their fixes.

:::table[Installation troubleshooting]{#tbl-install-troubleshooting}
| Symptom | Fix |
| --- | --- |
| Import error for `larecs` | Point `-I` at a directory that contains `larecs/` source or `larecs.mojoc`. |
| Compiler errors after a toolchain upgrade | Restore the locked environment with `pixi install --locked` and rebuild the package. |
:::
