# Autocycler module

A self-contained Nextflow plugin that runs [Autocycler](https://github.com/rrwick/Autocycler)'s
[fully automated assembly](https://github.com/rrwick/Autocycler/wiki/Fully-automated-assembly):
it assembles a long-read set with multiple assemblers across several read subsamples and
reconciles them into a single consensus assembly.

## Scope

- **In:** one long-read FASTQ(.gz) (`--long_reads`).
- **Out:** `<outdir>/01_assembly/autocycler_out/consensus_assembly.fasta` (+ `.gfa`), the
  per-job assemblies under `01_assembly/assemblies/`, and
  `01_assembly/assembly_summary.tsv` (how many of the expected assemblies went into the
  consensus; see *Failed assemblies* below), plus `<outdir>/manifest.json`, a NosoGraph
  Run Manifest describing the whole run (see *Run manifest* below).
- **Steps:** estimate genome size (optional) → subsample → assemble every
  `(assembler × subsample)` in parallel → compress → cluster → trim/resolve each cluster →
  combine.
- **Self-contained:** owns its params, process resources, and conda env (declared inline via
  `${moduleDir}`). No dependency on the parent repo's `nextflow.config` or `conda/` dir — the
  whole `modules/autocycler/` directory is portable.

Not in scope: short-read polishing / QC (those live in the parent pipeline), and the manual
curation steps from Autocycler's wiki (this is the *automated* path).

## Usage

Standalone (the module's `nextflow.config` is auto-loaded):

```bash
nextflow run ./autocycler --long_reads reads.fastq.gz [--genome_size 242000]
```

> Use `./autocycler` (or an absolute path), **not** `autocycler` — a bare name makes Nextflow
> try to pull `nextflow-io/autocycler` from GitHub.

From the parent repo:

```bash
nextflow run main.nf --pipeline autocycler --long_reads reads.fastq.gz
```

### Parameters

| Param | Default | Description |
|----|----|----|
| `--long_reads` | _(required)_ | Long-read FASTQ(.gz). |
| `--sample_id` | _(reads file name)_ | Sample id written to `manifest.json`. Defaults to the reads file name minus `.fastq(.gz)`/`.fq(.gz)`. |
| `--run_name` | `autocycler` | Run label in the manifest ids: assembly `{sample_id}_{run_name}`, contig `{sample_id}:{run_name}:{name}`. These match NosoGraph's KG export. |
| `--genome_size` | `null` | e.g. `5m`, `242000`. If unset, estimated with `autocycler helper genome_size`. |
| `--assemblers` | `flye,miniasm,raven` | Comma-separated. Each must be installed in the conda env. |
| `--subsample_count` | `4` | Number of read subsamples. |
| `--subsample_seed` | `0` | `autocycler subsample --seed`. `0` is Autocycler's own default, so results match earlier runs. |
| `--autocycler_allow_failed` | `true` | Drop an `(assembler × subsample)` job that produces no assembly (with a `WARN` in its task log) instead of failing it. |
| `--autocycler_max_failed` | _(20% of expected)_ | Maximum failed assemblies tolerated before the consensus step. Default: 20% of `assemblers × subsample_count`, rounded down, so at least 80% must succeed (4 × 3 = 12 → at most 2 failed). `0` = every assembly must succeed. |
| `--autocycler_tmpdir` | `/tmp` | Exported as `$TMPDIR` for the assembly and genome-size steps. Must be a **short** path on a disk with room (see Notes). |
| `--threads` | `4` | Threads per assembly job. |
| `--outdir` | `results` | Output directory. |
| `--container_registry` | `ghcr.io/minaminii` | Registry for the `bioinf-*` images (`-profile singularity`). |
| `--container_tag` | `latest` | Image tag; use a git SHA or `@sha256:<digest>` for a locked release. |
| `--singularity_binds` | _(derived)_ | Extra `singularity` bind flags. Empty by default (no external DB — `autoMounts` covers the work dir + staged reads); `-B <dir>` when `--autocycler_tmpdir` is not `/tmp`. |

### Profiles

| Profile | Effect |
|----|----|
| `micromamba` | Resolve the inline conda env with micromamba (`conda.useMicromamba`). |
| `singularity` | Run the frozen `bioinf-autocycler` container image instead of solving conda (disables conda; enables Singularity with `autoMounts`). |
| `test` | Disable conda so `-stub-run` works with no tools installed. |

### Notes

- **Failed assemblies:** Autocycler copes with a few missing or bad inputs, so one failed
  `(assembler × subsample)` job doesn't fail the sample. A job that produces no assembly
  (e.g. miniasm/minipolish's `Racon produced an empty output` on a one-read unitig, where
  `autocycler helper` still exits 0) emits nothing and logs a `WARN:` line. Before COMPRESS
  the workflow counts the assemblies: with more than `--autocycler_max_failed` failures it
  stops with `Autocycler: too many failed assemblies: N/M assemblies succeeded, F failed
  (max K allowed); missing: …`; otherwise it carries on and logs which ones are missing.
  `01_assembly/assembly_summary.tsv` records
  `expected / succeeded / failed / max_failed / missing` for every run, so a consensus built from
  fewer assemblies stays visible. Set `--autocycler_allow_failed false` to fail on the first
  missing assembly instead.
- **Run manifest:** `AUTOCYCLER_REPORT` writes `<outdir>/manifest.json`, following
  NosoGraph's Run Manifest v1.1 (`nosograph-py` `docs/MANIFEST.md`). Every path in it is
  relative to the manifest's folder. It declares one `autocycler_consensus` artifact per
  sample, carrying the full lineage:
  - `source_reads` → `subsamples[]`, each with its path and the `subsampling.seed`;
  - each subsample's `assemblies[]` (one per assembler) with a `status`. Failed assemblies
    stay in the list as `status: failed`, `path: null`, `contigs: []`;
  - the consensus `contigs[]` and `assembly_counts` (`expected`, `succeeded`, `failed`,
    `max_failed`, `missing`).

  Contig records use NosoGraph's KG fields: `contig_id`, `length`, `coverage` (from
  `depth=`), `is_circular`, `sequence_hash` (md5) and `attributes` (all header tags).
  Circularity comes from a `circular=` header tag. Without the tag it is `false` for flye
  and miniasm (they tag only circular contigs) and `null` (unknown) for raven and any other
  assembler. These rules were checked on the default flye/miniasm/raven stack only.
  A `pipeline_run` block records the Nextflow session, the module version and one entry per
  process: the seed and count on `AUTOCYCLER_SUBSAMPLE`, the assembler versions and counts on
  `AUTOCYCLER_ASSEMBLE`. A run that stops for too many failed assemblies writes no manifest.
- **Wrapper pipelines:** the summary is written by its own process, `AUTOCYCLER_SUMMARY`
  (default `publishDir`: `<outdir>/01_assembly`). A wrapper that publishes per sample must
  re-route it like the other steps, e.g.
  `withName: 'AUTOCYCLER_SUMMARY' { publishDir = [path: { "<per-sample root>/01_assembly" }, mode: 'copy'] }`.
  Re-route `AUTOCYCLER_REPORT` to the per-sample **root** too
  (`withName: 'AUTOCYCLER_REPORT' { publishDir = [path: { "<per-sample root>" }, mode: 'copy'] }`).
  The manifest's relative paths assume the other steps keep their default `01_assembly/…`
  sub-paths under that root. Subsampled reads are published double-nested, at
  `01_assembly/subsampled_reads/subsampled_reads/sample_NN.fastq`. The wrapper's own
  `manifest.name`/`version` is recorded as `pipeline_run.wrapper`.
- **Memory:** assembly jobs request 12 GB (measured peak RSS ≤ 6.3 GB, typically ~2.2 GB, for
  4–5.5 Mb bacterial genomes at ~25× per subsample), so several fit on one host. A job killed
  for memory (exit 137–140) is retried at 24 GB, then 36 GB; other errors still terminate.
- **Incremental reuse:** with `-resume` (and an intact `work/`), each `(assembler, subsample)`
  assembly is cached individually, so changing `--assemblers` reuses prior assemblies and only
  recomputes the cheaper compress→combine steps. Subsampling is deterministic for a given
  `--subsample_seed`. Reuse breaks if the conda env changes.
- **`-resume` and cluster/trim/combine:** these steps write into the directory they receive
  as input, which changes its mtime, so they use `cache 'lenient'` (path + size, not mtime)
  to stay cached. That relies on the directory's *size* not changing when files are added,
  which holds on ext4 (directories stay a fixed block size) but not on e.g. macOS APFS,
  where these steps re-run on `-resume`.
- **AVX2:** the conda env pins `racon`, `flye`, and `python` to builds that run on CPUs
  without AVX2 (see `conda/autocycler.yaml`). Relax on modern hardware.
- **Reproducible distribution = the container image.** `-profile singularity` runs the frozen
  `bioinf-autocycler` image (the conda solve happens once at build time and is frozen in the
  layers). Conda (`-profile micromamba`) re-solves the loose yaml against rolling channels and
  is the best-effort fallback for hosts without Singularity. Build/publish/pin instructions
  live in [`containers/README.md`](../../../containers/README.md).
- **`$TMPDIR`:** the assembly and genome-size steps set `TMPDIR=--autocycler_tmpdir`
  (default `/tmp`). `autocycler helper` and flye's `multiprocessing` build scratch there, and
  flye's AF_UNIX socket path (~108-char cap) overflows if `$TMPDIR` is the long Nextflow work
  dir, so keep the path **short** (e.g. `/scratch/ac`, not a deep project path). Concurrent
  assembly jobs can put >1 GB there, so point it at a disk with room when `/` is small.
  Under Singularity a non-`/tmp` dir is bound into the container automatically (via
  `--singularity_binds`); it must exist on the host.

## Test — Autocycler demo dataset

A small ONT dataset (~75 Mbp reads, 242 kb genome) from the Autocycler authors.

```bash
# 1. Fetch + unpack the demo reads
curl -L -o autocycler-demo-dataset.tar \
  https://github.com/rrwick/Autocycler/releases/download/v0.1.0/autocycler-demo-dataset.tar
tar -xf autocycler-demo-dataset.tar           # -> reads.fastq.gz, truth.fasta

# 2. Wiring check first (no tools needed)
nextflow run ./autocycler -profile test -stub-run \
  --long_reads reads.fastq.gz --genome_size 242000

# 3. Real run (uses the default flye,miniasm,raven)
nextflow run ./autocycler -profile micromamba \
  --long_reads reads.fastq.gz --genome_size 242000 --threads 16
```

Expected: `results/01_assembly/autocycler_out/consensus_assembly.fasta` — a ~242 kb assembly
you can compare against `truth.fasta` — and `results/01_assembly/assembly_summary.tsv`
showing `12 12 0 2` (all assemblies succeeded; up to 2 may fail), plus
`results/manifest.json`.

## Software dependencies

This pipeline ships each environment as a frozen Singularity/GHCR image (the reproducible
artifact; see [`containers/README.md`](../../../containers/README.md)) and, as a loose
fallback, the Conda environment files in `conda/*.yaml`.

A non-exhaustive list of tools includes Nextflow (Apache 2.0) and other bioinformatics tools defined in the Conda environment specifications.

All tools are distributed under their respective licenses. Please consult each tool’s documentation for license information.

---

## License

SPDX-License-Identifier: MPL-2.0

Copyright © 2026 Sara Wattanasombat

This project is licensed under the Mozilla Public License 2.0 (MPL-2.0).
A copy of the license is included in the LICENSE file, or available at https://mozilla.org/MPL/2.0/.

