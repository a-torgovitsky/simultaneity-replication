"""Construct and verify the retail county panel from the package root."""

import argparse
import csv
import fcntl
import filecmp
import gzip
import json
import math
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from functools import partial
from pathlib import Path

CODE = Path(__file__).resolve().parent
ROOT = CODE.parents[1]
COUNTY = ROOT / "data/all_pi_county_level.csv"
POLICY = ROOT / "data/retail-policy"
YEARS = range(2006, 2017)
COUNTY_FIELDS = [
  "fips_state",
  "fips_county",
  "product_module_code",
  "cal_time",
  "year",
  "semester",
  "module_by_time",
  "module_by_state",
  "region_by_module_by_time",
  "division_by_module_by_time",
  "ln_pricei2",
  "ln_cpricei2",
  "ln_quantity3",
  "ln_sales_tax",
  "DL.ln_pricei2",
  "DL.ln_cpricei2",
  "DL.ln_quantity3",
  "DL.ln_sales_tax",
  "base.sales",
  "sales",
  "N_store",
]
SAMPLE_COUNTS = (3_994_604, 2_111, 249, 10)


def file_id(path):
  stat = path.stat()
  return [stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns]


def check_county(path):
  """Check the county file against the panel definition and Table SA.3."""
  counties, modules, periods = set(), set(), set()
  # Track the modules observed in each county and semester while reading
  # the file once. No observations are written to disk or to the log.
  observed = {}
  count = 0
  with path.open(newline="", encoding="utf-8") as stream:
    rows = csv.reader(stream, strict=True)
    if next(rows, None) != COUNTY_FIELDS:
      raise ValueError(f"Expected the 21 county columns in order in {path}.")
    for count, row in enumerate(rows, 1):
      line = count + 1
      if len(row) != len(COUNTY_FIELDS):
        raise ValueError(f"Expected 21 columns on line {line}.")
      try:
        state, county, module, period, year, semester = map(int, row[:6])
        valid = int(row[-1]) > 0 and all(
          map(math.isfinite, map(float, row[6:-1]))
        )
      except ValueError:
        valid = False
      if not valid:
        raise ValueError(
          f"Invalid numeric value or store count on line {line}."
        )
      if not (
        2010 <= year <= 2014
        and semester in (1, 2)
        and period == 2 * year + semester
      ):
        raise ValueError(f"Invalid semester on line {line}.")
      key = (state, county, period)
      if key not in observed:
        observed[key] = set()
      if module in observed[key]:
        raise ValueError(
          f"County, module and semester must be unique (line {line})."
        )
      observed[key].add(module)
      counties.add((state, county))
      modules.add(module)
      periods.add(period)
  counts = (count, len(counties), len(modules), len(periods))
  if counts != SAMPLE_COUNTS:
    raise ValueError(
      f"Expected {SAMPLE_COUNTS} rows, counties, modules and periods. Found {counts}."
    )
  print(
    f"County structure and sample counts match Table SA.3 ({count:,} rows).",
    flush=True,
  )


def retail_command():
  override = os.environ.get("RETAIL_RSCRIPT")
  command = shlex.split(override) if override else ["Rscript"]
  if not command:
    raise ValueError("RETAIL_RSCRIPT must name an Rscript executable.")
  rscript = executable(command[0])
  if not rscript:
    raise ValueError(f"Could not find {command[0]}. Put Rscript on PATH.")
  # Raw jobs change directories and run this same Rscript with --vanilla.
  command[0] = rscript
  lock = json.loads((ROOT / "renv.lock").read_text())
  version = lock["R"]["Version"]
  package = lock["Packages"]["data.table"]["Version"]
  check = f"""
    if (getRversion() != "{version}" ||
        !requireNamespace("data.table", quietly = TRUE) ||
        packageVersion("data.table") != "{package}") {{
      stop("Preparing the retail data requires R {version} and data.table {package}. ",
           "See scripts/retail/README.md for setup.")
    }}
    message("Verified R {version} and data.table {package}.")
  """
  subprocess.run([*command, "-e", check], cwd=ROOT, check=True)
  return command


def write_json(path, value):
  temporary = path.with_suffix(".tmp")
  temporary.write_text(json.dumps(value, sort_keys=True))
  temporary.replace(path)


def delivery_files(raw):
  files = (CODE / "inputs.txt").read_text().splitlines()
  missing = [name for name in files if not (raw / name).is_file()]
  if missing:
    raise ValueError(
      f"Missing {len(missing)} inputs under {raw}. First missing file: {missing[0]}. "
      "See scripts/retail/README.md and set RAW to the directory of the raw files."
    )
  # This module has no 2009 delivery. The quarterly regression uses every available year.
  if (raw / "nielsen/2009/Movement_Files/0501_2009/1276_2009.tsv").exists():
    raise ValueError(
      "The 2009 movement file for 0501M1276 is outside the paper's vintage."
    )
  for name in files:
    if not (raw / name).stat().st_size:
      raise ValueError(f"Empty input file: {name}.")
  print(f"Found {len(files):,} input files.", flush=True)
  return files


def run_modules(pool, workers, function, values):
  # Bound the queue so a failed module stops new work from being scheduled.
  remaining = iter(values)
  active = set()
  while True:
    while len(active) < workers:
      value = next(remaining, None)
      if value is None:
        break
      active.add(pool.submit(function, value))
    if not active:
      return
    done, active = wait(active, return_when=FIRST_COMPLETED)
    for future in done:
      future.result()


def unpack(source, target):
  with gzip.open(source, "rb") as src, target.open("wb") as dest:
    shutil.copyfileobj(src, dest)


def executable(name):
  # Jobs change directories. Resolve relative paths from the package root.
  path = shutil.which(name)
  return os.path.abspath(path) if path else None


class Preparation:
  def __init__(self, options, rscript):
    self.work = options.work.resolve()
    self.raw = options.raw.resolve()
    self.jobs = options.jobs
    self.stata = executable(options.stata)
    self.r = rscript
    self.config = json.loads((CODE / "modules.json").read_text())
    self.chains = self.config["chain"]
    self.modules = self.config["price_program"]
    self.primary = [code for codes in self.chains.values() for code in codes]
    self.env = dict(
      os.environ,
      RETAIL_MATH=str(self.work / "math"),
      R_LIBS_USER=str(self.work / "library"),
    )
    self.env.setdefault("STATATMP", str(self.work / "scratch"))
    self.env.setdefault("TMPDIR", str(self.work / "scratch"))

  def check_software(self):
    if not self.stata:
      raise ValueError("Install Stata and set STATA to its executable.")
    for name in ("jobs", "scratch"):
      (self.work / name).mkdir(exist_ok=True)
    lock = json.loads((CODE / "renv.lock").read_text())
    versions = ",".join(
      f'"{name}"="{entry["Version"]}"'
      for name, entry in lock["Packages"].items()
    )
    # R prints 4.6.0-1 as 4.6.0.1. Compare version objects, not their text.
    expr = f"""
      if (getRversion() != "{lock["R"]["Version"]}")
        stop("Expected R {lock["R"]["Version"]}, found ", getRversion())
      versions <- c({versions})
      for (p in names(versions)) {{
        loadNamespace(p)
        if (packageVersion(p) != package_version(versions[[p]]))
          stop("Expected ", p, " ", versions[[p]], ", found ", packageVersion(p))
      }}
    """

    def verify_packages():
      return subprocess.run(
        [self.r, "--vanilla", "-e", expr],
        cwd=self.work,
        env=self.env,
        capture_output=True,
        text=True,
      )

    result = verify_packages()
    if result.returncode:
      subprocess.run(
        [self.r, "--vanilla", CODE / "restore.R", self.work / "library"],
        cwd=ROOT,
        check=True,
      )
      result = verify_packages()
    if result.returncode:
      raise ValueError(
        result.stderr.strip() or "Could not verify the raw-data R installation."
      )
    self.stata_job("stata-check", ["which fmerge", "which gcollapse"])
    print(
      "Verified raw-data R, package versions and Stata commands.", flush=True
    )

  def prepare(self, deliveries):
    self.check_software()
    for name in [
      "blocks",
      "monthly",
      "quarterly",
      "maps/module_brand_by_module",
      "primary/tax_by_module_by_year",
      "Data/Nielsen",
      "rates/Geography crosswalks",
      "rates/Temporary",
    ]:
      (self.work / name).mkdir(exist_ok=True, parents=True)
    for name, target in {
      "code": CODE,
      "inputs": self.raw,
      "policy": POLICY,
      "geography": ROOT / "data/retail-geography",
    }.items():
      link = self.work / name
      if not link.is_symlink():
        link.symlink_to(target, target_is_directory=True)
      if link.resolve() != target:
        raise ValueError(
          f"{link} points to another input. Use a new WORK directory."
        )
    if not (self.work / "math").is_file():
      subprocess.run(
        [sys.executable, CODE / "build-math.py", self.work / "math"], check=True
      )
    # Retain local file metadata in WORK to avoid resuming a partial run
    # with different inputs, programs or executables.
    dependencies = [
      *sorted(CODE.glob("*.R")),
      *sorted(CODE.glob("*.do")),
      CODE / "prepare.py",
      CODE / "build-math.py",
      CODE / "math.c",
      CODE / "modules.json",
      CODE / "sample-modules.txt",
      CODE / "inputs.txt",
      CODE / "renv.lock",
      self.work / "math",
      Path(self.stata),
      Path(self.r),
      POLICY / "Module_exemptions_by_state.dta",
      POLICY / "expanded_state_sales.csv",
      POLICY / "taxability.csv.gz",
      ROOT / "data/retail-geography/population.csv.gz",
    ]
    config_file = self.work / "build.json"
    config = {
      "dependencies": {str(p): file_id(p) for p in dependencies},
      "deliveries": {name: file_id(self.raw / name) for name in deliveries},
    }
    if config_file.exists() and json.loads(config_file.read_text()) != config:
      raise ValueError(
        "Software or input files changed. Set WORK to a new directory."
      )
    write_json(config_file, config)

  def stata_job(self, name, commands):
    job = self.work / "jobs" / name
    job.mkdir(exist_ok=True)
    # Stata batch mode may return zero after a do-file error. A last statement records success.
    success = job / "success"
    success.unlink(missing_ok=True)
    run = [
      "clear all",
      "set more off",
      "set type float",
      "cd ../..",
      *commands,
      f'file open done using "jobs/{name}/success", write replace',
      "file close done",
    ]
    (job / "run.do").write_text("\n".join(run) + "\n")
    subprocess.run(
      [self.stata, "-b", "do", "run.do"], cwd=job, env=self.env, check=True
    )
    if not success.is_file():
      log = job / "run.log"
      raise ValueError(f"Stata stopped in {name}. See {log}")

  def r_job(self, script, *args):
    subprocess.run(
      [self.r, "--vanilla", f"code/{script}", *args],
      cwd=self.work,
      env=self.env,
      check=True,
    )

  def step(self, name, outputs, run):
    marker = self.work / "jobs" / (name + ".json")
    paths = [self.work / p for p in outputs]
    if (
      marker.exists()
      and all(path.is_file() for path in paths)
      and json.loads(marker.read_text()) == [file_id(path) for path in paths]
    ):
      return
    marker.unlink(missing_ok=True)
    print(f"Preparing {name}.", flush=True)
    run()
    write_json(marker, [file_id(path) for path in paths])

  def monthly_block(self, key):
    year, code = key
    group, module = code.split("M")
    name = f"{year}-{code}"
    self.step(
      name,
      [f"blocks/{name}.dta"],
      partial(
        self.stata_job, name, [f"do code/monthly.do {year} {group} {module}"]
      ),
    )

  def quarterly_module(self, code):
    group, module = code.split("M")
    name = f"group_{group}_module_{module}"
    outputs = [
      f"quarterly/{prefix}_{name}.csv"
      for prefix in ("Index", "Quantity_index", "UPC")
    ]

    def run():
      self.r_job(self.modules[code], code)
      self.r_job("quantity.R", code)

    self.step("quarterly-" + code, outputs, run)

  def primary_module(self, code):
    group, module = code.split("M")
    branch = next(
      name.split("-")[0] for name, codes in self.chains.items() if code in codes
    )
    files = [
      f"Indices_group_{group}_module_{module}{suffix}.dta"
      for suffix in ("", "_current_base_Q4")
    ]

    def run():
      scratch = self.work / "scratch" / code
      scratch.mkdir(exist_ok=True)
      self.stata_job(
        "primary-" + code, [f"do code/primary.do {group} {module} {branch}"]
      )
      for name in files:
        (scratch / name).replace(self.work / "primary" / name)
      shutil.rmtree(scratch)

    self.step("primary-" + code, ["primary/" + name for name in files], run)

  def county_rates(self):
    rates = "rates/county_monthly_tax_rates."

    def counties():
      unpack(
        self.work / "geography/population.csv.gz",
        self.work / "rates/population.csv",
      )
      self.stata_job("county-rates", ["do code/county-rates.do"])

    self.step("county-rates", [rates + "csv", rates + "dta"], counties)

  def lookups(self):
    maps = ["maps/module_brand.dta"]
    maps.extend(
      f"maps/{kind}_{year}.dta"
      for year in YEARS
      for kind in ("stores", "upc_version")
    )
    maps.extend(
      "maps/module_brand_by_module/module_brand_group_{}_module_{}.dta".format(
        *c.split("M")
      )
      for c in self.modules
    )
    self.step(
      "lookups",
      maps,
      partial(
        self.stata_job,
        "lookups",
        ['do code/lookups.do "' + " ".join(self.modules) + '"'],
      ),
    )

  def movement(self):
    monthly = self.config["monthly"]
    # Assemble the monthly files in the order specified in modules.json.
    blocks = sorted(
      {
        (master[:4], code)
        for master, codes in monthly.items()
        for code in codes
      }
    )
    with ThreadPoolExecutor(self.jobs) as pool:
      run_modules(pool, self.jobs, self.monthly_block, blocks)
      for master, codes in monthly.items():
        paths = [f'"blocks/{master[:4]}-{code}.dta"' for code in codes]
        commands = [
          "use " + paths[0] + ", clear",
          *["append using " + p for p in paths[1:]],
          f'save "monthly/{master}", replace',
        ]
        self.step(
          master,
          ["monthly/" + master],
          partial(self.stata_job, master, commands),
        )
      run_modules(pool, self.jobs, self.quarterly_module, self.modules)
      run_modules(pool, self.jobs, self.primary_module, self.primary)

  def chain_indices(self):
    split_files = [
      "primary/tax_by_module_by_year/Sales_wtd_tx_rt_group_{}_module_{}_year_{}.dta".format(
        *code.split("M"), year
      )
      for code in self.primary
      for year in YEARS
    ]
    self.step(
      "module-taxes",
      split_files,
      partial(
        self.stata_job,
        "module-taxes",
        [
          'global primary_modules "' + " ".join(self.primary) + '"',
          "do code/module-taxes.do",
        ],
      ),
    )
    for branch in ("food", "nonfood"):
      steps = [
        f'do code/chain.do {branch} "{" ".join(codes)}"'
        for phase, codes in self.chains.items()
        if phase.startswith(branch + "-")
      ]
      self.step(
        "chain-" + branch,
        [f"Data/Nielsen/Price_quantity_indices_{branch}.dta"],
        partial(self.stata_job, "chain-" + branch, steps),
      )

  def store_panel(self):
    self.step(
      "policy-calendar",
      ["rates/taxability.csv"],
      partial(
        unpack, POLICY / "taxability.csv.gz", self.work / "rates/taxability.csv"
      ),
    )
    for script, outputs in [
      ("food-csv", ["Data/Nielsen/price_quantity_indices_food.csv"]),
      (
        "sales",
        [
          "Data/sales_monthly_2006-2016.csv",
          "Data/sales_quarterly_2006-2016.csv",
        ],
      ),
      ("quarterly-taxes", ["Data/quarterly_tax_rates.csv"]),
      ("append-prices", ["Data/Nielsen/Quarterly_old_pi.csv"]),
      (
        "append-quantities",
        ["Data/Nielsen/Quarterly_quantity_quality_indices.csv"],
      ),
      ("semester", ["Data/Nielsen/semester_nielsen_data.csv"]),
      ("store-panel", ["all_pi.csv"]),
    ]:
      arguments = self.modules if script.startswith("append-") else ()
      self.step(script, outputs, partial(self.r_job, script + ".R", *arguments))
    return self.work / "all_pi.csv"

  def run(self, deliveries):
    self.prepare(deliveries)
    self.county_rates()
    self.lookups()
    self.movement()
    self.chain_indices()
    return self.store_panel()


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("action", choices=["build", "check", "versions"])
  parser.add_argument("--raw", type=Path, default="data/raw")
  parser.add_argument("--work", type=Path, default="data/retail-work")
  inputs = parser.add_mutually_exclusive_group()
  inputs.add_argument("--store", type=Path)
  inputs.add_argument(
    "--from-raw", action="store_true", help="Ignore the local store panel."
  )
  parser.add_argument("--jobs", type=int, default=1)
  parser.add_argument("--stata", default="stata-mp")
  args = parser.parse_args()
  if args.action == "check":
    if not COUNTY.is_file():
      raise FileNotFoundError(f"Missing {COUNTY}. Run make retaildata first.")
    check_county(COUNTY)
    return
  if args.jobs < 1:
    parser.error("--jobs must be positive")
  os.umask(0o077)
  args.work.mkdir(parents=True, exist_ok=True)
  with (args.work / ".lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    if args.action == "versions":
      command = retail_command()
      Preparation(args, command[0]).check_software()
      return
    source = args.store
    default_store = ROOT / "data/all_pi.csv"
    if source is None and not args.from_raw and default_store.is_file():
      source = default_store
    if source is None:
      deliveries = delivery_files(args.raw)
    command = retail_command()
    if source is None:
      source = Preparation(args, command[0]).run(deliveries)
    if not source.is_file():
      raise FileNotFoundError(source)
    with tempfile.TemporaryDirectory(
      dir=COUNTY.parent, prefix=".retail-"
    ) as directory:
      candidate = Path(directory) / COUNTY.name
      subprocess.run(
        [
          *command,
          str(ROOT / "R/retail-data.R"),
          str(source.resolve()),
          str(candidate),
        ],
        cwd=ROOT,
        check=True,
      )
      check_county(candidate)
      if COUNTY.exists() and not filecmp.cmp(candidate, COUNTY, shallow=False):
        raise ValueError(
          f"The new panel differs from {COUNTY}. The existing file was kept. "
          "Move it aside before rerunning to save a new version."
        )
      candidate.replace(COUNTY)
      print(f"Wrote {COUNTY}.", flush=True)


if __name__ == "__main__":
  try:
    main()
  except (
    OSError,
    ValueError,
    csv.Error,
    subprocess.CalledProcessError,
  ) as error:
    sys.exit(str(error))
