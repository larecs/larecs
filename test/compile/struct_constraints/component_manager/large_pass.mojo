# COMPILE-PASS

from std.builtin.variadics import TypeList

from larecs.component import ComponentManager, ComponentType


def main():
    """Binds a full component registry without constructing it."""
    comptime components = TypeList.splat[Trait=ComponentType, 256, Int]()
    var value: ComponentManager[*components]
