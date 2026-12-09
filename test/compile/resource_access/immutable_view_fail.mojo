# COMPILE-FAIL: expression must be mutable

from larecs import KernelContext, Components, Resources
from utils.resource_access_fixtures import Samples


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read[Samples]()
    ]
):
    context.resources.get[Samples]()._pointer[] = 9


def main():
    """Instantiates the contract under test."""
    pass
