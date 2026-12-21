# COMPILE-FAIL: ResourceTypes must list each resource type once

from larecs import ComponentTypes, ResourceTypes, World


def main():
    """Declares one resource type twice."""
    _ = World[ComponentTypes[Int32], ResourceTypes[Float64, Float64]]()
