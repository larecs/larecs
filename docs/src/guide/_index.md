+++
type = "docs"
title = "Guides"
weight = -1

[sidebar]
open = true
+++

Complete [Your first simulation](../start/first_simulation) before choosing a
task. Each guide extends the particle simulation with one feature.

| Guide | Tasks |
| --- | --- |
| [Model data with entities and components](data_model) | Define components, declare the world, keep entity handles, and read or change component values. |
| [Update entities with systems and kernels](systems_kernels) | Write kernels, declare their access, and order systems. |
| [Change entity structure](structural_changes) | Create and remove entities, add or remove components, and scope batches. |
| [Share values with resources](shared_resources) | Share values, read owning data on any target, and combine results from many invocations. |
| [Run kernels on threads and devices](execution_backends) | Run threaded host chunks or device launches, pass local values, and reuse device copies. |
| [Maintain particle locality](spatial_locality) | Classify particles, maintain placement, and select exact clusters. |

To contribute a change, follow [Develop a feature](development_workflow) from
feature branch through nightly testing and stable release review.

The [API reference](../larecs) documents every declaration.
