"""
Scriptflow for bounds estimation / inference in sales tax application.

`make retailest` runs the flow with the settings used in the paper
(OPT_KAPPA_ARGS in the Makefile).
"""

import scriptflow as sf
import scriptflow.core as sf_core
import scriptflow.runners as sf_runners
import getpass
import os
import shlex
import shutil
import subprocess
import tempfile
import time
import warnings
import itertools
from importlib.metadata import version


# ---------------------------------------------------------------------------
# Mode selection (set by cli.py before import)
# ---------------------------------------------------------------------------
MODE = os.environ.get("SFLOW_MODE")
if MODE is None:
  raise RuntimeError(
    "SFLOW_MODE not set. Use scriptflow_ghmtv CLI or set"
    " SFLOW_MODE=local|hpc|slurm."
  )

if MODE == "hpc":
  sf.init(
    {
      "executors": {
        "hpc": {
          "account": getpass.getuser(),
          "maxsize": 200,
          "modules": "julia/1.12.5",
          "walltime": "24:00:00",
        }
      },
      "debug": True,
    }
  )
elif MODE == "slurm":
  sf.init(
    {
      "executors": {
        "slurm": {
          "account": "general",
          "partition": "cpu",
          "user": getpass.getuser(),
          "maxsize": 200,
          "modules": "julia/1.12.5",
          "walltime": "24:00:00",
        }
      },
      "debug": True,
    }
  )
elif MODE == "local":
  sf.init(
    {
      "executors": {"local": {"maxsize": 6}},
      "debug": True,
    }
  )
else:
  raise ValueError(
    f"Unknown SFLOW_MODE: {MODE!r}. Use 'local', 'hpc' or 'slurm'."
  )


# ---------------------------------------------------------------------------
# Workarounds for scriptflow 0.2.4
# ---------------------------------------------------------------------------
# - Controller.notify sends a blocking HTTP request (no timeout) to
#   scriptflow.lamadon.com on every status change, so a slow or failed request
#   freezes or kills the controller. We switch it off.
# - HpcRunner.add reads an unset JOB_ID when qsub fails (e.g. "Invalid
#   credential"). That kills the controller loop and the flow hangs, with the
#   traceback only in scriptflow.log. We retry qsub instead.
# - HpcRunner.update polls plain qstat, which lists every job on the cluster
#   and can hang for 10+ minutes when the PBS server is busy, and it dies when
#   qstat fails. We poll `qstat -u $USER` instead and skip a poll that fails.
# - HpcRunner_slurm.add has the same unset-JOB_ID bug when sbatch fails. We
#   retry sbatch instead.
# - HpcRunner_slurm.update skips two header lines of squeue output, but squeue
#   prints one, so the first job listed is reported finished while it still
#   runs. It also ignores squeue's exit code, so a failed squeue reports every
#   job finished. We poll `squeue --noheader` and skip a poll that fails.
# - HpcRunner_slurm's template asks for --mem-per-cpu. Some clusters allocate
#   whole cores (2 CPUs) to a 1-CPU job, which doubles every job's memory.
#   We ask for --mem (per job) instead, as PBS's mem= does.
QSUB_WAIT = 15  # seconds between qsub attempts
QSTAT_TIMEOUT = 120  # seconds before a qstat poll is abandoned
SBATCH_WAIT = 15  # seconds between sbatch attempts
SQUEUE_TIMEOUT = 120  # seconds before a squeue poll is abandoned

if version("scriptflow") != "0.2.4":
  warnings.warn(
    f"scriptflow {version('scriptflow')} installed; the workarounds in sflow.py"
    " were written against 0.2.4. Check they still match.",
    RuntimeWarning,
  )


def _no_notify(self, running, capacity):
  pass


def _qsub(script_path):
  """Submit with qsub, retrying until the scheduler accepts the job."""
  attempt = 0
  while True:
    attempt += 1
    try:
      return subprocess.check_output(["qsub", script_path]).decode().strip()
    except subprocess.CalledProcessError as e:
      sf_core.console.log(
        f"[red]qsub failed (attempt {attempt}, exit {e.returncode});"
        f" retrying in {QSUB_WAIT}s[/red]"
      )
      time.sleep(QSUB_WAIT)


def _hpc_add(self, task):
  script = self.script_template.format(
    name=f"sf-{task.uid}",
    account=self.account,
    mem=task.mem,
    procs=task.ncore,
    modules=self.modules,
    walltime=self.walltime,
    wd=os.getcwd(),
    cmd=" ".join(task.get_command()),
  )
  with tempfile.NamedTemporaryFile(delete=False) as tmp:
    tmp.write(script.encode())
  self.processes[task.hash] = {
    "JOB_ID": _qsub(tmp.name),
    "job": task,
    "status": "S",
    "start": time.time(),
  }


def _job_number(job_id):
  # "12345.server" -> "12345", so a longer server suffix still matches
  return job_id.split(".")[0]


def _qstat_user():
  """Job states from `qstat -u $USER`, keyed by job number.

  Job rows look like
    12345.server  user  batch  sf-retail_logica  40403  --  1  10gb  24:00:00  C  --
  so the state is the second-to-last column. Header and separator lines don't
  start with a job number and are skipped.
  """
  out = subprocess.check_output(
    ["qstat", "-u", getpass.getuser()], timeout=QSTAT_TIMEOUT
  ).decode()
  status = {}
  for line in out.splitlines():
    vals = line.split()
    if vals and _job_number(vals[0]).isdigit():
      status[_job_number(vals[0])] = vals[-2]
  return status


def _hpc_update(self, controller):
  try:
    job_status = _qstat_user()
  except subprocess.CalledProcessError as e:
    sf_core.console.log(
      f"[red]qstat failed (exit {e.returncode}); skipping this poll[/red]"
    )
    return
  except subprocess.TimeoutExpired:
    sf_core.console.log(
      f"[red]qstat timed out after {QSTAT_TIMEOUT}s; skipping this poll[/red]"
    )
    return

  to_remove = []
  for k, p in self.processes.items():
    state = job_status.get(_job_number(p["JOB_ID"]))
    if state is None:
      # as in scriptflow: a job qstat no longer lists is done after 5 minutes
      if time.time() - p["start"] <= 5 * 60:
        continue
      state = "C"
    if state == "C":
      to_remove.append((k, p))

  for k, p in to_remove:
    del self.processes[k]
    controller.add_completed(p["job"])


def _sbatch(script_path, log_path):
  """Submit with sbatch, retrying until the scheduler accepts the job."""
  attempt = 0
  while True:
    attempt += 1
    try:
      out = subprocess.check_output(
        ["sbatch", "--parsable", "-o", log_path, script_path]
      )
      # --parsable prints "jobid" or "jobid;cluster"
      return out.decode().strip().split(";")[0]
    except subprocess.CalledProcessError as e:
      sf_core.console.log(
        f"[red]sbatch failed (attempt {attempt}, exit {e.returncode});"
        f" retrying in {SBATCH_WAIT}s[/red]"
      )
      time.sleep(SBATCH_WAIT)


def _slurm_add(self, task):
  script = self.script_template.format(
    name=task.uid,
    mem=task.mem,
    ncore=task.ncore,
    wd=os.getcwd(),
    cmd=" ".join(task.get_command()),
    account=self.account,
    partition=self.partition,
    modules=self.modules,
    walltime=self.walltime,
  )
  with tempfile.NamedTemporaryFile(delete=False, suffix=".sh") as tmp:
    tmp.write(script.encode())
  self.processes[task.hash] = {
    "JOB_ID": _sbatch(tmp.name, f"log/sf-{task.uid}.out"),
    "job": task,
    "status": "S",
  }


def _squeue_user():
  """IDs of the user's jobs that squeue still lists."""
  out = subprocess.check_output(
    ["squeue", "--user", getpass.getuser(), "--noheader", "--format=%i"],
    timeout=SQUEUE_TIMEOUT,
  ).decode()
  return set(out.split())


def _slurm_update(self, controller):
  try:
    listed = _squeue_user()
  except subprocess.CalledProcessError as e:
    sf_core.console.log(
      f"[red]squeue failed (exit {e.returncode}); skipping this poll[/red]"
    )
    return
  except subprocess.TimeoutExpired:
    sf_core.console.log(
      f"[red]squeue timed out after {SQUEUE_TIMEOUT}s; skipping this poll[/red]"
    )
    return

  to_remove = [
    (k, p) for k, p in self.processes.items() if p["JOB_ID"] not in listed
  ]
  for k, p in to_remove:
    del self.processes[k]
    controller.add_completed(p["job"])


sf_core.Controller.notify = _no_notify
sf_runners.HpcRunner.add = _hpc_add
sf_runners.HpcRunner.update = _hpc_update
sf_runners.HpcRunner_slurm.add = _slurm_add
sf_runners.HpcRunner_slurm.update = _slurm_update
sf_runners.HpcRunner_slurm.script_template = (
  sf_runners.HpcRunner_slurm.script_template.replace(
    "--mem-per-cpu={mem}G", "--mem={mem}G"
  )
)


# ---------------------------------------------------------------------------
# Memory allocation per task group (GB, HPC only)
# ---------------------------------------------------------------------------
MEM = {
  "logical": 10,
  "precomp_full": 100,
  "precomp_lim": 20,
  "fit_full": 25,
  "fit_sim": 5,  # fit_lim and fit_sim
  "inf_lim": 25,
  "est_lim": 5,  # pop_lim, est_sim, and est_opt
  "sim_data": 20,
  "agg": 20,  # sim_agg and agg
}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def format_cmd(julia_code: str) -> list[str]:
  """Build a command list for julia -e that works with both
  local and HPC runners.

  Returns a list so sf.Task.__init__ skips shlex.split.
  - Local (uses Popen): each element is an argv entry,
    so we don't want shell quoting.
  - HPC (PBS or Slurm): elements are joined with spaces into
    a bash line — shlex.quote wraps the code so bash
    passes it as one argument to julia -e.
  """
  full_julia = f"using SupplyAndDemandWithHeterogeneity; {julia_code}"
  if MODE in ("hpc", "slurm"):
    return ["julia", "--project", "-e", shlex.quote(full_julia)]
  else:
    # JULIA_BIN comes from the Makefile, e.g. "julia +1.12.5"
    julia = shlex.split(os.environ.get("JULIA_BIN", "julia"))
    return [*julia, "--project", "-e", full_julia]


def task(*, cmd, name, outputs=None, memory=None):
  """Create an sf.Task; returns None if all outputs already exist."""
  if outputs is not None and all(os.path.isfile(f) for f in outputs):
    return None
  kwargs = {"cmd": format_cmd(cmd), "name": name}
  if outputs is not None:
    kwargs["outputs"] = outputs
  t = sf.Task(**kwargs)
  if MODE in ("hpc", "slurm") and memory is not None:
    t = t.set_memory(memory)
  return t


def bag(*tasks):
  """Wrapper around sf.bag that filters out None (skipped) tasks."""
  return sf.bag(*[t for t in tasks if t is not None])


def bool_to_int(s: str) -> str:
  if s == "true":
    return "1"
  if s == "false":
    return "0"
  raise ValueError(f"Expected Julia Bool literal 'true' or 'false' (got {s!r})")


def rid(
  *,
  i=None,
  l=None,
  kap=None,
  tp=None,
  r1=None,
  zoutman=None,
  drop=None,
  pweight=None,
  pen=None,
) -> str:
  """
  Python analogue of the Julia _rid helper.

  All non-(i, l, kap, r1) args are passed as strings representing Julia literals:
    - tp like ":bdp" or ":bsp"  -> contributes "bdp"/"bsp"
    - r1 (float) for discrete targets -> appended to tp, e.g. "dicd0.08"
    - zoutman/pweight/pen like "true"/"false" -> contributes z0/z1 etc.
    - drop like ":none" / ":onlyq" -> contributes "dnone" / "donlyq".
  i, l, kap are numeric (int/float) and contribute
  "i{...}", "l{...}", "kap{...}".
  """
  parts = []

  if i is not None:
    parts.append(f"i{i}")

  if l is not None:
    parts.append(f"l{l}")

  if kap is not None:
    parts.append(f"kap{kap}")

  if tp is not None:
    if not tp.startswith(":"):
      raise ValueError(
        f"tp must be a Julia Symbol string like ':bdp' (got {tp!r})"
      )
    tp_str = tp[1:]
    parts.append(f"{tp_str}{r1}" if r1 is not None else tp_str)

  if zoutman is not None:
    parts.append(f"z{bool_to_int(zoutman)}")

  if drop is not None:
    if not drop.startswith(":"):
      raise ValueError(
        f"drop must be a Julia Symbol string like ':none' (got {drop!r})"
      )
    parts.append(f"d{drop[1:]}")

  if pweight is not None:
    parts.append(f"w{bool_to_int(pweight)}")

  if pen is not None:
    parts.append(f"p{bool_to_int(pen)}")

  return "_".join(parts)


def r1_vals(tname, r1_range):
  """Discrete targets return r1_range (or [] if None); non-discrete targets return [None].
  Pass r1_range=None to skip discrete targets in certain task groups."""
  if tname in {":dicd", ":ddwl"}:
    return r1_range if r1_range is not None else []
  return [None]


def rf_kwargs(rf_method) -> str:
  """Julia kwargs that pick the estimator of the limited-info moments.

  rf_method: "raw" or "residual" (RF_METHODS in src/rfcoeff.jl).
  """
  return f"rfmethod = :{rf_method}"


def r1_kwarg(r1) -> str:
  """Pass r1 as a julia kwarg when working with discrete welfare targets."""
  return f", r1={r1}" if r1 is not None else ""


# ---------------------------------------------------------------------------
# Flows
# ---------------------------------------------------------------------------
async def flow_opt_kappa(
  *,
  ny,
  nz,
  pen_lambda,
  lrange,
  tp_range,
  zout_range,
  drop_range,
  pweight_range,
  kaprange,
  nsim,
  r1_range=None,
  refresh=False,
  out="opt_kappa",
  rf_method="raw",
):
  """
  Optimal kappa selection via Monte Carlo.

  Finds optimal kappa values by simulating data from penalized full-info DGPs,
  computing limited-info bound estimates for the simulated data, then using the
  RMSE-minimizing kappa for limited-info estimation on real data.

    1. Logical bounds (marginal targets) + precompute full info
       + precompute lim info (all l x drop)
    2. Fit full info model (per zoutman)
       + fit lim info model (per l x drop x pweight x zoutman)
       + lim info CI (per l x target x drop x zoutman)
    3. Lim info pseudo-population bounds under the full info DGP
       (per l x target x drop x zoutman)
       + simulate data (per i x l x drop x zoutman)
    4. Fit lim info model on simulated data
       (per i x l x drop x pweight x zoutman)
    5. Est lim info bounds on simulated data
       (per i x l x kap x target x drop x pweight x zoutman)
    6. Aggregate simulation results to find optimal kappa
       (per l x target x drop x pweight x zoutman)
    7. Est lim info bounds with optimal kappa on real data
       (per l x target x drop x pweight x zoutman)
    8. Aggregate final results
  """
  pen = "true"

  # Directories
  match, inter, res = f"{out}/match", f"{out}/inter", f"{out}/res"
  sim = f"{out}/sim"
  sim_match, sim_inter, sim_res = f"{sim}/match", f"{sim}/inter", f"{sim}/res"

  for d in (match, inter, res, sim, sim_match, sim_inter, sim_res):
    if refresh:
      if os.path.isdir(d):
        warnings.warn(
          f"Directory exists; deleting and recreating: {d}",
          RuntimeWarning,
        )
        shutil.rmtree(d)
      else:
        warnings.warn(f"Directory missing; creating: {d}", RuntimeWarning)
    os.makedirs(d, exist_ok=True)

  # Logical bounds (marginal targets only) + precompute full info + precompute
  # lim info
  logical = [
    task(
      cmd=f'retail_logical({tname}, "{res}"{r1_kwarg(r1)})',
      name=f"retail_logical_{rid_out}",
      outputs=[f"{res}/logical_{rid_out}.csv"],
      memory=MEM["logical"],
    )
    for tname in tp_range
    for r1 in r1_vals(tname, None)
    for rid_out in [rid(tp=tname, r1=r1)]
  ]

  precomp_full = task(
    cmd=f'retail_precompute("{match}"; ny={ny}, nz={nz})',
    name="retail_precompute_full",
    outputs=[
      f"{match}/data_full.jld2",
      f"{match}/fitmodel_grid.csv",
    ],
    memory=MEM["precomp_full"],
  )

  precomp_lim = [
    task(
      cmd=(
        f'retail_precompute({l}, {drop}, "{match}";'
        f" {rf_kwargs(rf_method)})"
      ),
      name=f"retail_precompute_lim_{rid_out}",
      outputs=[f"{match}/data_lim_{rid_out}.jld2"],
      memory=MEM["precomp_lim"],
    )
    for (l, drop) in itertools.product(lrange, drop_range)
    for rid_out in [rid(l=l, drop=drop)]
  ]

  await bag(*logical, precomp_full, *precomp_lim)

  # Fit full info + fit lim info + lim info inference
  fit_full = [
    task(
      cmd=(
        f'retail_fit({zoutman}, "{match}", "{inter}";'
        f" pen={pen}, pen_lambda={pen_lambda})"
      ),
      name=f"retail_fit_full_{rid_out}",
      outputs=[f"{inter}/inter_full_{rid_out}.jld2"],
      memory=MEM["fit_full"],
    )
    for zoutman in zout_range
    for rid_out in [rid(zoutman=zoutman, pen=pen)]
  ]

  fit_lim = [
    task(
      cmd=(
        f'retail_fit({l}, {drop}, {pweight}, {zoutman}, "{match}", "{inter}")'
      ),
      name=f"retail_fit_lim_{rid_out}",
      outputs=[f"{inter}/inter_lim_{rid_out}.jld2"],
      memory=MEM["fit_sim"],
    )
    for (l, drop, pweight, zoutman) in itertools.product(
      lrange, drop_range, pweight_range, zout_range
    )
    for rid_out in [rid(l=l, zoutman=zoutman, drop=drop, pweight=pweight)]
  ]

  inf_lim = [
    task(
      cmd=f'retail_inf({l}, {tname}, {drop}, {zoutman}, "{match}", "{res}"{r1_kwarg(r1)})',
      name=f"retail_inf_lim_{rid_out}",
      outputs=[f"{res}/inf_lim_{rid_out}.csv"],
      memory=MEM["inf_lim"],
    )
    for (l, tname, drop, zoutman) in itertools.product(
      lrange, tp_range, drop_range, zout_range
    )
    for r1 in r1_vals(tname, r1_range)
    for rid_out in [rid(l=l, tp=tname, r1=r1, drop=drop, zoutman=zoutman)]
  ]

  await bag(*fit_full, *fit_lim, *inf_lim)

  # Lim info pseudo-population bounds + Simulate data from full info DGP
  # (excluding discrete targets)
  pop_lim = [
    task(
      cmd=(
        f"retail_pop({l}, {tname}, {drop}, {zoutman},"
        f' "{inter}", "{res}"; pen={pen})'
      ),
      name=f"retail_pop_lim_{rid_out}",
      outputs=[f"{res}/pop_lim_{rid_out}.csv"],
      memory=MEM["est_lim"],
    )
    for (l, tname, drop, zoutman) in itertools.product(
      lrange, tp_range, drop_range, zout_range
    )
    for r1 in r1_vals(tname, None)
    for rid_out in [rid(l=l, tp=tname, zoutman=zoutman, drop=drop, pen=pen)]
  ]

  sim_data = [
    task(
      cmd=(
        f"retail_sim_data({i}, {l}, {drop},"
        f' {zoutman}, {pen}, "{inter}", "{sim_match}";'
        f" {rf_kwargs(rf_method)})"
      ),
      name=f"retail_sim_data_{rid_out}",
      outputs=[f"{sim_match}/data_lim_{rid_out}.jld2"],
      memory=MEM["sim_data"],
    )
    for (i, l, drop, zoutman) in itertools.product(
      range(1, nsim + 1), lrange, drop_range, zout_range
    )
    for rid_out in [rid(i=i, l=l, drop=drop, zoutman=zoutman, pen=pen)]
  ]

  await bag(*pop_lim, *sim_data)

  # Fit lim info model on simulated datasets
  fit_sim = [
    task(
      cmd=(
        f"retail_fit({l}, {drop}, {pweight},"
        f' {zoutman}, "{sim_match}", "{sim_inter}";'
        f" i={i}, pen={pen})"
      ),
      name=f"retail_fit_sim_{rid_out}",
      outputs=[f"{sim_inter}/inter_lim_{rid_out}.jld2"],
      memory=MEM["fit_sim"],
    )
    for (i, l, drop, pweight, zoutman) in itertools.product(
      range(1, nsim + 1), lrange, drop_range, pweight_range, zout_range
    )
    for rid_out in [
      rid(i=i, l=l, zoutman=zoutman, drop=drop, pweight=pweight, pen=pen)
    ]
  ]

  await bag(*fit_sim)

  # Lim info bound estimates on simulated data (excluding discrete targets)
  est_sim = [
    task(
      cmd=(
        f"retail_est({l}, {kap}, {tname}, {drop},"
        f" {pweight}, {zoutman},"
        f' "{sim_inter}", "{sim_match}", "{sim_res}";'
        f" i={i}, pen={pen})"
      ),
      name=f"retail_est_sim_{rid_out}",
      outputs=[f"{sim_res}/est_lim_{rid_out}.csv"],
      memory=MEM["est_lim"],
    )
    for (i, l, kap, tname, drop, pweight, zoutman) in itertools.product(
      range(1, nsim + 1),
      lrange,
      kaprange,
      tp_range,
      drop_range,
      pweight_range,
      zout_range,
    )
    for r1 in r1_vals(tname, None)
    for rid_out in [
      rid(
        i=i,
        l=l,
        kap=kap,
        tp=tname,
        zoutman=zoutman,
        drop=drop,
        pweight=pweight,
        pen=pen,
      )
    ]
  ]
  marginal_tp_count = sum(1 for tp in tp_range for _ in r1_vals(tp, None))
  total = (
    nsim
    * len(lrange)
    * len(kaprange)
    * marginal_tp_count
    * len(drop_range)
    * len(pweight_range)
    * len(zout_range)
  )
  print(f"est_sim: {len(est_sim)} tasks remaining out of {total}")
  await bag(*est_sim)

  # Aggregate simulated data estimates to find optimal kappa (marginal targets only)
  sim_agg = [
    task(
      cmd=(
        f"retail_sim_agg({l}, {tname}, {drop},"
        f" {pweight}, {zoutman}, {pen},"
        f' "{sim_res}", "{res}", "{sim}")'
      ),
      name=f"retail_sim_agg_{rid_out}",
      outputs=[
        f"{sim}/opt_kappa_{rid_out}.jld2",
        f"{sim}/mse_by_kappa_{rid_out}.csv",
      ],
      memory=MEM["agg"],
    )
    for (l, tname, drop, pweight, zoutman) in itertools.product(
      lrange, tp_range, drop_range, pweight_range, zout_range
    )
    for r1 in r1_vals(tname, None)
    for rid_out in [
      rid(l=l, tp=tname, zoutman=zoutman, drop=drop, pweight=pweight, pen=pen)
    ]
  ]

  await bag(*sim_agg)

  # Lim info bound estimates with optimal kappa on original data (all targets incl. discrete)
  # (we use marginal optimal kappas to get estimates for discrete targets)
  est_opt = [
    task(
      cmd=(
        f"retail_est({l}, nothing, {tname}, {drop},"
        f" {pweight}, {zoutman},"
        f' "{inter}", "{match}", "{res}";'
        f' pen={pen}, inkap="{sim}"{r1_kwarg(r1)})'
      ),
      name=f"retail_est_opt_{rid_out}",
      outputs=[f"{res}/est_lim_{rid_out}.csv"],
      memory=MEM["est_lim"],
    )
    for (l, tname, drop, pweight, zoutman) in itertools.product(
      lrange, tp_range, drop_range, pweight_range, zout_range
    )
    for r1 in r1_vals(tname, r1_range)
    for rid_out in [
      rid(
        l=l,
        tp=tname,
        r1=r1,
        zoutman=zoutman,
        drop=drop,
        pweight=pweight,
        pen=pen,
      )
    ]
  ]

  await bag(*est_opt)

  # Aggregate final results
  agg = task(
    cmd=f'retail_agg("{res}")',
    name="retail_agg_opt_kappa",
    memory=MEM["agg"],
  )
  await agg
