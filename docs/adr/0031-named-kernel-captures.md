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

Two supported forms were tried for the comparison:

- `StringLiteral[a]() == StringLiteral[b]()` stays unresolved while parsing,
  even for equal strings.
- Comparing two types parameterized by the names resolves only when they are
  identical. Different names stay unresolved, so the lookup cannot skip a
  declaration that does not match.

A kernel generic over a capture name, such as `def kernel[n: StringLiteral]`,
cannot write that capture: the name comparison stays unresolved, so writability
is unknown and `context.capture.get[n]() += 1` fails as immutable. It can read
the capture only through `rebind` to the declared type, because the value type
is unresolved too.

Duplicate names are reported where the declaration is used, not where it is
written. Running the kernel fails with `Duplicate capture name 'name'`, and a
kernel body that needs the type of a repeated name, such as a write, fails while
parsing with a diagnostic naming `DuplicateCaptureName["name"]`. A kernel that
is never run and never needs that type compiles. Using an undeclared name in a
way that needs its type fails while parsing in the same way, naming
`UndeclaredCaptureName["name"]`.

A `where` clause on `KernelContext` would reject a duplicate at the kernel
signature, but was not adopted. Mojo 1.0 accepts only a string literal as its
message and prints the constraint unevaluated, so the diagnostic cannot name the
capture, and the kernel body is then not checked. Every generic function that
names `KernelContext` with generic captures would also have to repeat the
clause.

## Evidence

[Requirement ECS-24](../requirements.md),
[implementation](../../src/larecs/experimental/capture.mojo),
[tests](../../test/capture_test.mojo), and
[compile fixtures](../../test/compile/capture_names).
[Issue #358](https://github.com/larecs/larecs/issues/358) tracks the change.
