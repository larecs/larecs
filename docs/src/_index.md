+++
type = "docs"
title = "Larecs🌲"
summary = "Larecs🌲 – Lightweight archetype-based ECS for Mojo."
breadcrumbs = false
+++

Larecs🌲 is a lightweight, performance-oriented archetype-based ECS for
[Mojo](https://www.modular.com/mojo)🔥.
Larecs was inspired by the Go ECS [Arche](https://github.com/mlange-42/arche)
and [Ark](https://github.com/mlange-42/ark);
its storage and execution architecture has since diverged.

## Features

- Archetype storage and compile-time access checks through Mojo parameters
- Native support for [resources](guide/shared_resources) and scheduling
- Systems can run their component-processing kernels on the host or (experimentally) on an [accelerator device](guide/execution_backends) via `WorldAccessor.run(..., backend=ExecutionBackend.DEVICE)`
- Optimize memory locality by defining a [row layout policy](guide/spatial_locality)
- Tested and benchmarked

## What is an ECS?

ECS stands for Entity Component System. It is a software architecture pattern
centered around the idea that physical resources (execution time, memory,
etc.) should be used efficiently. In an ECS the application domain is modelled
using the three concepts the pattern is named after: entities, components and
systems.

**Entities** are handles that refer to a certain individual, in
OOP these are called _objects_. Apart from OOP entities do not store the
data associated with them directly but only hold a unique identifier which
can be used to look up the data which is stored in components.

**Components** are user-defined data types and hold the concrete data of the
entities. They are stored in a cache-optimized data structure that can be
indexed using the identifier of an entity to retrieve its data.

**Systems** implement the behavior of the program by pairing a query with a
function. The query names the component types an entity must have, and
optionally those it must not have. The ECS runs the function once for every
entity that matches the query, to transform the ECS state by giving it access
to each entity’s component values.

## Getting Started

To build your first simulation, [install Larecs](start/installation) and
follow [Your first simulation](start/first_simulation). Two further tutorials
extend the same particles with
[creation and removal](start/growing_simulation) and
[shared configuration](start/shared_configuration).

After that guides explain each Larecs concept in depth:

- [Entities and components](guide/data_model)
- [Systems and kernels](guide/systems_kernels)
- [Batch creation and removal](guide/structural_changes)
- [Resources](guide/shared_resources)
- [Threaded and device execution](guide/execution_backends)
- [Row layout policy](guide/spatial_locality)

If you want to dig into the details the [API reference](larecs) documents all
declarations.
