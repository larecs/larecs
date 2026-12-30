"""Experimental Larecs APIs that may change or be removed without notice.

Importing from this module opts into APIs outside the stable semantic
versioning guarantee of the root `larecs` package.

## Kernel captures

Kernel captures bind host-local values to a kernel invocation or a removal
predicate. They are experimental because capture bindings, like resource
references, carry origins that the compiler does not track as disjoint.
Mutable captures can therefore alias until they receive disjoint origins as
component references did
([#333](https://github.com/larecs/larecs/issues/333)).

Each capture has a compile-time name that its declaration, its binding, and the
kernel's access share:

```text
captures=Captures[ReadCapture["factor", Int32]]()   # declaration
world.run[scale](read_capture["factor"](factor))    # binding
context.capture.get["factor"]()                     # access in the kernel
```

Exports:
 - capture.CaptureSpec
 - capture.CaptureBindingType
 - capture.Captures
 - capture.ReadCapture
 - capture.MutCapture
 - capture.read_capture
 - capture.mut_capture
"""

from .capture import (
    CaptureSpec,
    CaptureBindingType,
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)
