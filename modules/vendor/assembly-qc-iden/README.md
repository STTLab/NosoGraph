# assembly-qc-iden module

A self-contained Nextflow module that runs **QUAST**, **CheckM2**, and **BLAST** on one
sample's assembly FASTA and emits QC + identification artefacts in a fixed layout that
NosoGraph's KG exporter consumes. It mirrors the `bacterial-assembly` and
`kraken2-classify` modules and is published as a subtree split branch
(`workflow-assembly-qc-iden`) that NosoGraph imports under `modules/vendor/`.

## Scope

- **In:**
  - `--assembly` — assembler consensus/polished multi-FASTA (required).
  - `--reads` — long-read FASTQ(.gz) for QUAST read-mapping stats (optional).
  - `--reference` — reference FASTA for QUAST reference-based stats (optional).
  - `--checkm2_db` — `uniref100.KO.1.dmnd` (required for CheckM2).
  - `--blast_db` — formatted nucleotide BLAST DB prefix (optional; BLAST is skipped
    with a warning when unset or set to `false`/`none`).
  - `--blast_taxdb` — folder holding `taxdb.btd`/`taxdb.bti` for scientific names
    (optional; defaults to the `--blast_db` folder).
- **Out** (all paths relative to `<outdir>`; NosoGraph sets `outdir` to `<outdir>/<sample_id>`):
  - `quast_results/report.tsv` — native QUAST report.
  - `checkm2_results/quality_report.tsv` — native CheckM2 report (`Completeness`,
    `Contamination`).
  - `blast/<sample_id>.blast.outfmt6.tsv` — raw megablast hits (17-column outfmt 6).
  - `blast/<sample_id>.contig_identification.tsv` — normalized best-hit-per-contig table.
  - `versions/<tool>.txt` — captured tool versions, per process.
- **Self-contained:** owns its params, process resources, and conda envs (declared inline
  via `${moduleDir}`). No dependency on the parent repo's `nextflow.config` or `conda/`
  dir — the whole `assembly-qc-iden/` directory is portable.

Not in scope: knowledge-graph CSV emission and Neo4j loading — those stay NosoGraph-owned
(`report/kg_export.py`). This module produces tool outputs only.

## Usage

Standalone (the module's `nextflow.config` is auto-loaded):

```bash
nextflow run ./assembly-qc-iden \
  --sample_id CI16 --assembly contigs.fasta \
  --checkm2_db /path/to/uniref100.KO.1.dmnd \
  --blast_db   /path/to/blastdb/core_nt \
  --blast_taxdb /path/to/blastdb/taxdb \
  --reads long_reads.fastq.gz --reference ref.fasta   # blast_taxdb/reads/reference optional
```

> Use `./assembly-qc-iden` (or an absolute path), **not** `assembly-qc-iden` — a bare name
> makes Nextflow try to pull it from GitHub.

### Parameters

| Param | Default | Description |
|----|----|----|
| `--sample_id` | _(required)_ | Sample name; scopes outputs and names the BLAST files. |
| `--assembly` | _(required)_ | Assembler consensus/polished FASTA. |
| `--reads` | _(none)_ | Long-read FASTQ(.gz) for QUAST read-mapping stats. |
| `--reference` | _(none)_ | Reference FASTA for QUAST reference-based stats. |
| `--tech` | `nanopore` | `nanopore` \| `pacbio` — picks the QUAST read flag. |
| `--checkm2_db` | _(required for CheckM2)_ | Path to `uniref100.KO.1.dmnd`. |
| `--blast_db` | _(none: BLAST skipped)_ | Formatted nucleotide DB prefix. Unset, empty/valueless, `false` or `none` skip BLAST with a warning, so a `.env` default can be turned off per run with `--blast_db false`. |
| `--blast_taxdb` | _(the `--blast_db` folder)_ | Folder holding `taxdb.btd`/`taxdb.bti`. Prepended to `$BLASTDB` so `ssciname` resolves. |
| `--blast_max_target_seqs` | `5` | `blastn -max_target_seqs`. |
| `--blast_evalue` | `1e-10` | `blastn -evalue`. |
| `--threads` | `4` | Threads per process. |
| `--quast_mem` / `--checkm2_mem` / `--blast_mem` | `8 GB` / `32 GB` / `16 GB` | Per-process memory. |
| `--outdir` | `results` | Output directory. |
| `--container_registry` | `ghcr.io/minaminii` | Registry for the `bioinf-*` images (`-profile singularity`). |
| `--container_tag` | `latest` | Image tag; use a git SHA or `@sha256:<digest>` for a locked release. |
| `--singularity_binds` | _(derived)_ | Extra `singularity` bind flags. Defaults to `-B <parent of --checkm2_db>`, `-B <parent of --blast_db>` and `-B <--blast_taxdb>`; override e.g. `-B /db/root`. |

### Profiles

| Profile | Effect |
|----|----|
| `micromamba` | Resolve the inline conda envs with micromamba (`conda.useMicromamba`). |
| `singularity` | Run the frozen `bioinf-*` container images instead of solving conda (disables conda; enables Singularity with `autoMounts` + `--singularity_binds`). |
| `test` | Disable conda **and** drop all process memory requests to 1 GB, so `-stub-run` works on any node with no tools installed. |

### Output contract notes

- **Join key (critical):** the `contig` value in `contig_identification.tsv` is the FASTA
  header token up to the first whitespace, byte-identical to the input — BLAST's `qseqid`
  is truncated the same way. NosoGraph joins identification onto contig nodes by this exact
  string; any renaming/truncation/re-sorting breaks the join.
- **Empty values:** missing identification fields are the empty string `""`, never
  `NA`/`null`/`-` (NosoGraph's `LOAD CSV` guards on `<> ''`). No-hit contigs still appear,
  with empty fields.
- **Determinism:** best hit per contig is chosen by max bitscore, then min e-value, then
  lexicographically smallest accession.

### Notes

- **Reproducible distribution = the container images.** `-profile singularity` runs the frozen
  `bioinf-quast` / `bioinf-checkm2` / `bioinf-blast` images (the conda solve happens once at
  build time and is frozen in the layers). Conda (`-profile micromamba`) re-solves the loose
  yamls against rolling channels and is the best-effort fallback for hosts without Singularity.
  Build/publish/pin instructions live in [`containers/README.md`](../../../containers/README.md).
- **AVX2:** the target test server (Xeon E5-2670 v0) lacks AVX2. `conda/quast.yaml`
  (`quast=5.2.0`) and `conda/blast.yaml` (`blast=2.16.0`) have no mandatory AVX2 codepath;
  CheckM2's tensorflow stack lives in its own env (`conda/checkm2.yaml`, pinning `numpy <2`
  so tensorflow 2.17's C-extensions don't crash) for the same isolation reason as the
  `bacterial-assembly` module — that yaml is the build source for the shared `bioinf-checkm2`
  image. Pin to AVX2-safe builds if any tool ever SIGILLs.
- **BLAST DB:** written DB-agnostic (`--blast_db` = any formatted nucleotide DB), so you
  can validate against a small DB (e.g. SSU) while production points at core_nt.
- **BLAST taxonomy names:** `blastn` finds `taxdb.btd`/`taxdb.bti` only via `$BLASTDB` or
  the working directory, not via the folder `-db` points at. The task therefore exports
  `BLASTDB=<--blast_taxdb or the --blast_db folder>` (keeping any inherited `$BLASTDB`
  after it). If every hit still comes back with `ssciname = N/A`, the task log carries a
  `WARN:` line; point `--blast_taxdb` at the folder with the taxdb files. Under
  Singularity that folder must be bound (it is by default; see `--singularity_binds`).
- **Skipping BLAST:** with no usable `--blast_db`, the workflow logs a warning, does not
  run BLAST, and the `blast` emit is empty (no `blast/` folder is published).
- **QUAST retry:** QUAST downloads `gridss-1.4.1.jar` into its env on first use, and two
  first runs sharing a fresh env can race on it. QUAST is retried once on failure, which
  clears that race (the jar is in place by then). A genuine QUAST error fails after the retry.

## Test — wiring check

No tools or DBs needed; validates the channel/process graph end to end:

```bash
nextflow run ./assembly-qc-iden -profile test -stub-run \
  --sample_id CI16 --assembly dummy.fa \
  --checkm2_db dummydb --blast_db dummydb
```

Expect `QUAST`, `CHECKM2`, and `BLAST` to execute as stubs and emit the §7 filenames
(`quast_results/report.tsv`, `checkm2_results/quality_report.tsv`,
`blast/CI16.blast.outfmt6.tsv`, `blast/CI16.contig_identification.tsv`).
With `--blast_db false` (or no `--blast_db`), only `QUAST` and `CHECKM2` run.

## Software dependencies

This pipeline ships each environment as a frozen Singularity/GHCR image (the reproducible
artifact; see [`containers/README.md`](../../../containers/README.md)) and, as a loose
fallback, the Conda environment files in `conda/*.yaml`.

A non-exhaustive list of tools includes Nextflow (Apache 2.0), QUAST, CheckM2, and
BLAST+.

All tools are distributed under their respective licenses. Please consult each tool's
documentation for license information.

---

## License

SPDX-License-Identifier: MPL-2.0

Copyright © 2026 Sara Wattanasombat

This project is licensed under the Mozilla Public License 2.0 (MPL-2.0).
A copy of the license is included in the LICENSE file, or available at https://mozilla.org/MPL/2.0/.
