from std.python import Python
from std.sys import argv
from larecs import World, ComponentTypes, ResourceTypes
from tracy import frame_mark
from parameters import Parameters
from systems import move, accelerate, add_satellites, position_to_numpy
from components import Position, Velocity


def update(
    mut world: World[
        ComponentTypes[Position, Velocity], ResourceTypes[Parameters]
    ],
    step: Float64,
) raises:
    """Advances the simulation by the whole time steps that fit.

    Args:
        world: Simulation state and its time-step parameters.
        step: Requested time interval in seconds.

    Raises:
        Error: If parameters are missing or a kernel invocation fails.
    """
    ref parameters = world.resources.get[Parameters]()
    for _ in range(Int(step / parameters.dt)):
        world.run[move]()
        world.run[accelerate]()
        frame_mark()


def main() raises:
    var world = World[
        ComponentTypes[Position, Velocity], ResourceTypes[Parameters]
    ]()

    world.resources.add(Parameters(dt=0.1, mass=5.972e24))

    add_satellites(world, 300)

    var plt = Python.import_module("matplotlib.pyplot")
    var fig = plt.figure()
    var ax = plt.gca()
    plt.show(block=False)

    for _ in range(1000):
        # Update every 600s = 10 minutes
        update(world, 600)
        var data = position_to_numpy(world)

        ax.clear()
        ax.scatter(data.T[0], data.T[1], s=0.1)
        var scale = 1e8
        ax.set_xlim(Python.tuple(-scale, scale))
        ax.set_ylim(Python.tuple(-scale, scale))
        fig.canvas.draw()
        fig.canvas.flush_events()

    print("Done")

    plt.show(block=True)
