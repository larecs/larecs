# COMPILE-FAIL: expression must be mutable

from larecs import KernelContext, Filter, Resources
from utils.resource_access_fixtures import Plain


def bad(
    context: KernelContext[Filter().include[Int32](), Resources().read[Plain]()]
):
    context.resources.get[Plain]().value = 9


def main():
    """Instantiates the contract under test."""
    pass
