+++
type = "docs"
title = "Larecs🌲"
summary = "Larecs🌲 – Lightweight archetype-based ECS for Mojo."
breadcrumbs = false
+++

Larecs🌲 is a lightweight, performance-oriented archetype-based ECS for
[Mojo](https://www.modular.com/mojo)🔥. An archetype is a set of component
types. Larecs stores entities with the same archetype together, so the values
of one component type lie next to each other in memory.

Larecs took inspiration from the Go ECS
[Arche](https://github.com/mlange-42/arche) and
[Ark](https://github.com/mlange-42/ark), but its storage and execution
architecture has since diverged.

## Features

- Archetype storage and compile-time access checks through Mojo parameters
- Native support for [resources](guide/shared_resources) and scheduling
- Systems can run kernels on the host or, experimentally, on an
  [accelerator device](guide/execution_backends) with
  `WorldAccessor.run(..., backend=ExecutionBackend.DEVICE)`
- Optimize memory locality by defining a
  [row layout policy](guide/spatial_locality)
- Tested and benchmarked

## What is an ECS?

ECS stands for Entity Component System, a software architecture pattern. It
separates identity (entities), data (components), and behavior (systems). This
separation lets a program process the same kind of data for many entities
together. The program can also choose a memory layout for that work.

**Entities** are handles, and each handle identifies one individual. An entity
is like an object's identity in OOP, but the entity holds no data itself. You
use the handle to look up the entity's components.

**Components** are user-defined structs. Each component holds one aspect of an
entity's data, such as a position.

**Systems** hold application logic, and each system runs once per simulation
step. A system runs kernels. A kernel is a function that loops over every
entity that matches a filter. The filter names the components that an entity
must have and, optionally, the components that it must not have.

## Getting Started

To build your first simulation, [install Larecs](start/installation) and follow
[Your first simulation](start/first_simulation). Two more tutorials extend that
particle simulation with [creation and removal](start/growing_simulation) and
[shared configuration](start/shared_configuration).

After that, guides explain each Larecs concept in depth:

- [Entities and components](guide/data_model)
- [Systems and kernels](guide/systems_kernels)
- [Batch creation and removal](guide/structural_changes)
- [Resources](guide/shared_resources)
- [Threaded and device execution](guide/execution_backends)
- [Row layout policy](guide/spatial_locality)

For full details, see the [API reference](larecs), which documents all
declarations.
