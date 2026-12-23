"""Build the log/exp helper on x86-64 Linux using the public glibc 2.17 sysroot."""

import argparse
import os
import platform
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

SYSROOT = "sysroot_linux-64=2.17=h4a8ded7_13"


def sysroot_objects(work, prefix):
  # Conda verifies the download against the channel's package metadata.
  if prefix is None:
    prefix = work / "sysroot-env"
    subprocess.run(
      [
        os.environ.get("CONDA", "conda"),
        "create",
        "--yes",
        "--no-default-packages",
        "--no-deps",
        "--override-channels",
        "--channel",
        "https://conda.anaconda.org/conda-forge",
        "--prefix",
        prefix,
        SYSROOT,
      ],
      env=dict(
        os.environ, CONDA_SAFETY_CHECKS="enabled", CONDA_REGISTER_ENVS="false"
      ),
      check=True,
    )
  record = prefix / "conda-meta" / (SYSROOT.replace("=", "-") + ".json")
  if not record.is_file():
    raise ValueError(
      f"Expected {SYSROOT} in the Conda environment at {prefix}."
    )
  library = prefix / "x86_64-conda-linux-gnu/sysroot/usr/lib64"
  for name in ("libc.a", "libm.a", "crt1.o", "crti.o", "crtn.o"):
    shutil.copyfile(library / name, work / name)


def check_math(work):
  # Check each function below, at and above its natural reference point.
  checks = [
    ("log", (0.5, 1.0, 2.0), (-0.6931471805599453, 0.0, 0.6931471805599453)),
    ("exp", (-1.0, 0.0, 1.0), (0.36787944117144233, 1.0, 2.718281828459045)),
  ]
  for operation, values, expected in checks:
    (work / "input").write_bytes(struct.pack("<3d", *values))
    subprocess.run(
      [work / "math", operation, "input", "result"], cwd=work, check=True
    )
    actual = struct.unpack("<3d", (work / "result").read_bytes())
    if actual != expected:
      raise ValueError(f"Unexpected {operation} results for {values}: {actual}")


def build(output, prefix):
  if platform.system() != "Linux" or platform.machine() != "x86_64":
    raise SystemExit("Build and run the raw-data environment on x86-64 Linux.")
  output.parent.mkdir(parents=True, exist_ok=True)
  with tempfile.TemporaryDirectory(dir=output.parent) as temp:
    work = Path(temp).resolve()
    sysroot_objects(work, prefix)

    def obj(name):
      return subprocess.check_output(
        ["gcc", "-print-file-name=" + name], text=True
      ).strip()

    def gcc(*args):
      subprocess.run(["gcc", *args], cwd=work, check=True)

    gcc(
      "-std=c99",
      "-O2",
      "-fno-builtin-log",
      "-fno-builtin-exp",
      "-fno-pie",
      "-c",
      Path(__file__).resolve().with_name("math.c"),
      "-o",
      "math.o",
    )
    gcc(
      "-no-pie",
      "-static",
      "-nostdlib",
      "-o",
      "math",
      "crt1.o",
      "crti.o",
      obj("crtbeginT.o"),
      "math.o",
      "-Wl,--start-group",
      "libm.a",
      "libc.a",
      "-lgcc",
      "-lgcc_eh",
      "-Wl,--end-group",
      obj("crtend.o"),
      "crtn.o",
    )
    check_math(work)
    (work / "math").replace(output)
    print("The log and exp examples passed.")


if __name__ == "__main__":
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("output", type=Path)
  parser.add_argument(
    "--prefix",
    type=Path,
    help=f"use an existing Conda environment with {SYSROOT}",
  )
  args = parser.parse_args()
  build(args.output.resolve(), args.prefix)
