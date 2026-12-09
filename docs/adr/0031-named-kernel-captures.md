---
id: "0031"
title: "Kernel captures are addressed by name"
status: accepted
status_notes: Implemented; captures remain experimental (decision 0029).
---

# Decision 0031: Kernel captures are addressed by name

## Context

Kernels read captures by slot index. Value types are generic and may repeat, so
swapping two captures of one type in the declaration or at the call site
compiled and silently read the wrong value.

## Decision

Every declaration and binding carries a compile-time name, and kernels read
captures only by that name:
`ReadCapture["factor", Int32]`, `read_capture["factor"](factor)`, and
`context.capture.get["factor"]()`. Index access is removed.

Bindings are matched to declarations by name, so they may be passed in any
order. Duplicate declared names, bindings that are undeclared, repeated, or
missing, type or mutability mismatches, and access to an undeclared name are
compile errors that name the capture. Access conventions, device copy-back, the
per-invocation borrow, and the threaded-backend restriction are unchanged.

## Rationale

- A name states which value is read, at the declaration, the call site, and the
  access.
- Type-keyed access, as used by resources, would require a new type per
  capture, which removes the advantage of captures over resources.
- Keeping index access alongside names would keep the order-dependent form.
- Checking positional bindings against the names would still make the call site
  depend on declaration order.

## Consequences

Every capture declaration, binding, and access must be rewritten. `CaptureSpec`
and `CaptureBindingType` implementations declare `name_value`, the literal
string of the name.

The type of `context.capture.get[name]()` depends on the name and must be known
while the kernel body is parsed. Mojo 1.0 does not evaluate string equality
there, so names are compared with the compiler's internal KGEN string equality
expression. That expression is not a public Mojo interface and must be checked
when the compiler is upgraded; `test/capture_test.mojo` and
`test/compile/capture_names` fail to compile if it stops working.

Duplicate names are reported when a kernel using the declaration is run, not
where the declaration is written. Using an undeclared name in a way that needs
its type fails while parsing, with a diagnostic naming
`UndeclaredCaptureName["name"]`.

## Evidence

[Requirement ECS-24](../requirements.md),
[implementation](../../src/larecs/experimental/capture.mojo),
[tests](../../test/capture_test.mojo), and
[compile fixtures](../../test/compile/capture_names).
[Issue #358](https://github.com/larecs/larecs/issues/358) tracks the change.
