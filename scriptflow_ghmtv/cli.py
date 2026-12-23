"""
Command-line interface for the scriptflow flow behind Table 2 and Figure 14.

`make retailest` runs it with the settings used in the paper (OPT_KAPPA_ARGS in
the Makefile).
"""

import click
import os
import asyncio
import inspect
import numpy as np


def csv_ints(ctx, param, value):
  """Parse comma-separated integers: '1,2,3' -> [1, 2, 3]"""
  if value is None:
    return None
  return [int(x) for x in value.split(",")]


def csv_strs(ctx, param, value):
  """Parse comma-separated strings: ':bdp,:bsp' -> [':bdp', ':bsp']"""
  if value is None:
    return None
  return [x.strip() for x in value.split(",")]


def csv_floats(ctx, param, value):
  """Parse comma-separated floats: '0.08,0.12' -> [0.08, 0.12]"""
  if value is None:
    return None
  return [float(x) for x in value.split(",")]


@click.group()
def cli():
  pass


@cli.command()
@click.argument("name")
@click.option(
  "--mode", required=True, type=click.Choice(["local", "hpc", "slurm"])
)
@click.option(
  "--prod",
  is_flag=True,
  help="41 values of kappa and 200 simulations, as in the paper."
  " Otherwise 2 values of kappa and 2 simulations, for a quick check.",
)
@click.option(
  "-f", "--force", default=None, help="Glob pattern to force re-run tasks"
)
@click.option(
  "--refresh",
  is_flag=True,
  help="Delete the flow's output directories first, so every task reruns.",
)
# Settings
@click.option("--pen-lambda", type=float, default=0.1)
@click.option("--ny", type=int, default=5)
@click.option("--nz", type=int, default=5)
@click.option(
  "--nsim",
  type=int,
  default=None,
  help="Number of simulations (default: 200 with --prod, 2 without)",
)
# Lists (comma-separated)
@click.option("--lrange", default="1,2", callback=csv_ints, help="e.g. 1,2")
@click.option(
  "--tp-range", default=":bdp,:bsp,:micd,:mdwl,:dicd,:ddwl", callback=csv_strs
)
@click.option("--zout-range", default="true,false", callback=csv_strs)
@click.option("--drop-range", default=":onlyq", callback=csv_strs)
@click.option("--pweight-range", default="true", callback=csv_strs)
@click.option(
  "--r1-range",
  default="0,0.02,0.04,0.06,0.08,0.1,0.12,0.14,0.16,0.18,0.2",
  callback=csv_floats,
  help="e.g. 0,0.1,0.2",
)
@click.option(
  "--out-dir",
  default=None,
  help="Override output directory (default: flow-specific)",
)
@click.option(
  "--rf-method",
  type=click.Choice(["raw", "residual"]),
  default="raw",
  help="Limited-info moments from powers of residuals or of raw P, Q.",
)
def run(
  name,
  mode,
  prod,
  force,
  refresh,
  pen_lambda,
  ny,
  nz,
  nsim,
  lrange,
  tp_range,
  zout_range,
  drop_range,
  pweight_range,
  r1_range,
  out_dir,
  rf_method,
):

  # discrete welfare targets require r1-range
  if any(tp in {":dicd", ":ddwl"} for tp in tp_range) and not r1_range:
    raise click.UsageError(
      "--r1-range is required when --tp-range includes :dicd or :ddwl"
    )

  # --prod sets the kappa grid and the number of simulations; --nsim overrides
  # the latter
  if prod:
    nkap, nsim_default = 40, 200
  else:
    nkap, nsim_default = 1, 2
  if nsim is None:
    nsim = nsim_default
  kaprange = np.linspace(-4, 4, nkap + 1)

  # Set MODE env var BEFORE importing sflow (which reads it at import time)
  os.environ["SFLOW_MODE"] = mode

  from scriptflow_ghmtv import sflow
  from scriptflow.cli import main
  from scriptflow.glob import get_main_controller

  controller = get_main_controller()
  controller.set_force_string(force)

  flow_fn = getattr(sflow, f"flow_{name}", None)
  if flow_fn is None:
    available = [
      attr.removeprefix("flow_")
      for attr in dir(sflow)
      if attr.startswith("flow_") and callable(getattr(sflow, attr))
    ]
    raise click.BadParameter(
      f"No flow named 'flow_{name}' in sflow.py. Available: {', '.join(available)}"
    )

  # Build full kwargs dict
  all_kwargs = {
    "pen_lambda": pen_lambda,
    "ny": ny,
    "nz": nz,
    "nsim": nsim,
    "kaprange": kaprange,
    "lrange": lrange,
    "tp_range": tp_range,
    "r1_range": r1_range,
    "zout_range": zout_range,
    "drop_range": drop_range,
    "pweight_range": pweight_range,
    "rf_method": rf_method,
    "refresh": refresh,
  }

  # if we don't specify out dir we should use flow-specific defaults in sflow.py
  if out_dir is not None:
    all_kwargs["out"] = out_dir

  # Only pass kwargs the flow function actually accepts
  sig = inspect.signature(flow_fn)
  kwargs = {k: v for k, v in all_kwargs.items() if k in sig.parameters}

  # Wrap flow to bake in kwargs (main() calls await func() with no args)
  async def wrapped():
    await flow_fn(**kwargs)

  asyncio.run(main(wrapped, controller))


if __name__ == "__main__":
  cli()
