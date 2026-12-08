# COMPILE-FAIL: expression must be mutable

from larecs import KernelContext, Filter, Resources
from utils.resource_access_fixtures import Counter


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.write[Counter]()
    ]
):
    context.resources.get[Counter]().value = Pointer[Int32, MutUntrackedOrigin](
        unsafe_from_address=8
    )


def main():
    """Instantiates the contract under test."""
    pass
