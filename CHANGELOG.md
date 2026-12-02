<!-- SPDX-License-Identifier: MPL-2.0 -->
# Changelog

All notable changes to NosoGraph are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/). Prereleases
carry a suffix: `-demo.N` for demo builds, `-rc.N` for release candidates.

## [Unreleased]

> **Breaking KG change.** Graphs loaded with earlier Cypher templates keep stale
> `CLASSIFIED_IN` edges and a string-typed `BioDataFile.compressed`; reload or
> migrate them.

### Added
- **`nosograph assembly autocycler --assemblers <a>,<b>,...`** sets the Autocycler stack
  as an option, the same as `nosograph assembly autocycler,<a>,<b>,...`. Giving the stack both
  ways, or `--assemblers` with a single assembler, is an error that shows the command to use.
- **Vendored modules bumped** (autocycler 0.2.0, assembly-qc-iden 0.2.0, kraken2-classify):
  - Autocycler survives a few failed (assembler × subsample) assemblies. Up to
    `--autocycler_max_failed` may fail (default 20%, so 2 of 12); the count is written to
    `assembly/<run_name>/01_assembly/assembly_summary.tsv`, and the run writes a
    `manifest.json` at `assembly/<run_name>/`. New `--subsample_seed` and
    `--autocycler_tmpdir`. Assembly jobs start at 12 GB, not 32 GB, and retry with more
    memory when killed for running out of it. `-resume` now reuses the cluster, trim and
    combine steps.
  - BLAST finds `taxdb` in the DB's own folder (or `--blast_taxdb`), so hits get
    scientific names instead of `N/A`. QUAST retries once, to get past a failed first-run
    download when two runs start together.
  - `--kraken2_memory_mapping` runs Kraken2 on a DB larger than the machine's RAM.
- **`nosograph` writes Nextflow's log into the run's output folder**, e.g.
  `<outdir>/<sample_id>/assembly/flye/nextflow.log` or `<outdir>/<sample_id>/kraken2/nextflow.log`,
  instead of `.nextflow.log` in the launch directory. Nextflow keeps earlier logs there as
  `nextflow.log.1`, `.2`, …; `-log <file>` overrides the location.
- **`--run_name`** names an assembly run's folder, `<outdir>/<sample_id>/assembly/<run_name>/`,
  and its assembly and contig IDs. It defaults to the assembler (`flye`, `canu`,
  `unicycler`, `autocycler`), so runs of different assemblers on one sample sit side by
  side for comparison; set it to keep two runs of the same assembler, e.g.
  `--run_name autocycler_canu`. Kraken2 runs don't use it.
- **`nosograph` command** at the repo root: `nosograph assembly <assembler> ...` picks the
  pipeline from the assembler (`canu` / `flye` / `unicycler` → `bacterial-assembly`;
  `autocycler[,<assemblers>]` → `autocycler`) and passes everything else to `nextflow run`.
  `nosograph kraken2-classify ...` runs `--pipeline kraken2-classify`.
- **Installation defaults in `.env`.** A `.env` file next to the `nosograph` script (see
  `.env.example`; gitignored) sets parameters such as `checkm2_db`, `blast_db` and
  `kraken2_db` for every `nosograph` run, and `profile=` sets the default `-profile`. The
  command line still overrides them (another `-profile` replaces the default one), and
  `--<parameter> false` turns a parameter off for a run. Plain `nextflow run` does not read it.
- **QC and knowledge-graph export for `--pipeline autocycler`.** QUAST always runs
  on the consensus assembly; CheckM2 and BLAST run when `--checkm2_db` /
  `--blast_db` are given (the `assembly-qc-iden` processes, unchanged). The run now
  writes `<outdir>/<sample_id>/assembly/autocycler/kg/` with `Assembly.assembler = autocycler`, and
  `Contig.is_circular` is read from Autocycler's `circular=` FASTA header tags.
- **Unicycler assembler** for `--pipeline bacterial-assembly` (`--assembler unicycler`,
  from the vendored module bump in [#21](https://github.com/STTLab/NosoGraph/pull/21)):
  hybrid with `--read1`/`--read2`, long-read-only without; `--unicycler_mode` picks the
  bridging mode. Supplying only one of `--read1`/`--read2` is now an error.

### Fixed
- `--blast_db false` / `--checkm2_db false` on a plain `nextflow run` now skip BLAST / CheckM2 instead of running against a DB named `false`.
- **CheckM2 runs once per single-assembler run.** With `--blast_db`, a canu, flye or
  unicycler run used to run CheckM2 twice on the same assembly, and both copies were
  published to `checkm2_results/`. Now only the assembly step's CheckM2 runs, and
  `--blast_db` no longer requires `--checkm2_db`.
- **Every database folder is bound into the containers.** With more than one of
  `--checkm2_db`, `--blast_db` and `--kraken2_db` set, only the first module's database
  folder was bound under Singularity, so e.g. BLAST could not see its database when CheckM2's
  lived elsewhere. NosoGraph now binds all of them, alongside any `--singularity_binds`.
- **Flye `assembly_info.txt` is only used for Flye runs**, so a stale one left in
  `--outdir` can no longer be attached to a Canu or Unicycler assembly's contigs.
- **Kraken2 and BioDataFile templates now match the nosograph library schema.**
  `TaxonomicClassification` hangs off the FASTQ it consumed (`CLASSIFIED_FROM`)
  instead of `Sample-[:CLASSIFIED_IN]->`, with `tc.sample_id` as the per-sample
  anchor (new `TaxonomicClassification(sample_id)` index); `BioDataFile.compressed`
  is stored as a boolean. ([#19](https://github.com/STTLab/NosoGraph/pull/19))

### Changed
- **QUAST runs on every single-assembler run.** canu, flye and unicycler runs now get
  `quast_results/` and `versions/quast.txt` like Autocycler runs, instead of only when
  `--blast_db` was set. Their QC steps show as `ASSEMBLY_QC:QUAST` / `ASSEMBLY_QC:BLAST`.
- **All outputs now go under `<outdir>/<sample_id>/`, one folder per run.** Assemblies,
  polishing, QC, BLAST and Kraken2 results used to be written straight into `--outdir`,
  with only `kg/` under `<sample_id>/`. Now an assembly run, with its polishing, QC, BLAST
  and `kg/`, goes under `<sample_id>/assembly/<run_name>/` (e.g.
  `results/S01/assembly/flye/01_assembly/`), and a Kraken2 run, with its `kg/`, under
  `<sample_id>/kraken2/`. Several samples, and several assemblies of one sample, can share
  one `--outdir`. Scripts that read `<outdir>/01_assembly/…` or `<outdir>/<sample_id>/kg/`
  need the new paths. The vendored modules are unchanged: `conf/publish.config` re-points
  their `publishDir`.
- **Assembly and contig IDs carry the run name** so assemblies of one sample stay apart in
  the graph: `Assembly.assembly_id` is `<sample_id>_<run_name>` (was
  `<sample_id>_assembly`) and `Contig.contig_id` is `<sample_id>:<run_name>:<contig>` (was
  `<sample_id>:<contig>`). The input FASTQ row in `biodata_files.csv` now carries its
  `assembly_id`, and LOAD DATA step 14 links the reads to that assembly only. LOAD DATA
  steps 10–15 read `file:///<sample_id>/assembly/<run_name>/kg/…` and steps 17–18
  `file:///<sample_id>/kraken2/kg/…`. Re-export and reload graphs built from earlier runs.
- **The Kraken2 pipeline is described as read identity estimation and contaminant
  screening** in the README, wiki, help text and code comments, and its saved query is
  renamed **Read identity per sample (Kraken2)**.
- **Kraken2 KG file renamed: `meta_reads.csv` → `kraken2_reads.csv`** (in
  `<outdir>/<sample_id>/kraken2/kg/`), and LOAD DATA step 18 now reads the new name. Re-export, or
  rename the file, before loading Kraken2 outputs from earlier runs with the new templates.
  The exporter is now `report/kraken2_kg_export.py` (process `KRAKEN2_KG_EXPORT`).
- **`--sample_id` is now required for `--pipeline autocycler`** (it names the QC
  and `kg/` outputs). Existing Autocycler commands need it added.
- **Branch model:** `feat/…` / `fix/…` branches merge into `develop`; `develop`
  reaches `main` by pull request. Version tags are cut on `main` only. The
  per-release `vX.Y.x-demo.N` / `-rc.N` branches are retired (`v0.2.x-demo.1` is
  kept as the source of the 0.2 demo-kit).
- **Demo-kit distribution:** the gold demo-kit is no longer carried on a release
  branch; it is attached to the GitHub Release as
  `nosograph-demo-kit-<tag>.tar.gz` (+ `.sha256`).

## [0.3.0-rc.1] - 2026-08-15

Minor bump from `0.2.1-demo.1`, first release candidate of the 0.3 line. The
`--pipeline` selector `metagenomics` is **renamed** to `kraken2-classify`,
aligning the user-facing choice with the vendored module (`KRAKEN2_CLASSIFY`,
`modules/vendor/kraken2-classify/`) that has always backed it.

> **Breaking CLI change.** `--pipeline metagenomics` no longer runs — it now
> errors with *"Unknown --pipeline 'metagenomics'. Use: bacterial-assembly,
> autocycler, kraken2-classify"*. Update any scripts, scheduler jobs, or
> saved commands to `--pipeline kraken2-classify`. No alias is kept.

### Changed
- **`--pipeline metagenomics` renamed to `--pipeline kraken2-classify`** across
  the workflow (`main.nf`, `nextflow.config`) and documentation (`README.md`,
  wiki Pipeline/Knowledge-graph tutorials). The pipeline's behaviour, outputs,
  and KG schema are unchanged; only the selector token changed. Domain terms —
  the KG "metagenomics public extension", the `TaxonomicClassification` node
  label, and the historical `wf-metagenomics` references — are left as-is.

### Fixed
- **Cypher load templates updated for Neo4j 2025 / Desktop 2**
  (`assets/nosograph_cypher_templates.csv`). Every LOAD DATA query now uses the
  variable-scope `CALL (rec) { … }` subquery form — the scope-less
  `CALL { WITH rec … }` is deprecated — and drops the obsolete `:auto`
  implicit-transaction prefix, which errors in Neo4j Desktop 2. Load behaviour
  is unchanged; `… IN TRANSACTIONS OF N ROWS` still batches as before.

## [0.2.1-demo.1] - 2026-07-14

Patch bump from `0.2.0-demo.1`: a refresh of the vendored modules, plus the
call-site fix that the refresh turned out to require.

> **Behaviour change on the default invocation.** A long-read-only run (no
> `--read1`/`--read2`) previously failed with *"Pilon polishing (pilon_iter > 0)
> requires --read1 and --read2"*, because `pilon_iter` defaults to `1`. It now
> succeeds: the short-read polish is skipped and CheckM2 still runs, so these
> runs gain a `checkm2` QC result — and a populated `Assembly` QC block in the
> exported knowledge graph — where they previously produced nothing at all.

### Fixed
- **`main.nf` failed to compile against the refreshed `bacterial-assembly`.**
  The module's `BACTERIAL_ASSEMBLY` workflow gained a fourth input,
  `pilon_iter`, but `main.nf` still called it with three arguments. Because
  `main.nf` is a single script, the compile error aborted **every** pipeline,
  not just `bacterial-assembly` — `autocycler` and `metagenomics` were equally
  unrunnable. ([#17](https://github.com/STTLab/NosoGraph/pull/17))

### Changed
- **Long-read-only assembly is now a first-class mode.** `main.nf` mirrors the
  vendored `AUTO_BACTERIAL_ASSEMBLY` wrapper: with no short reads supplied it
  drops the Pilon polish and logs the decision, rather than erroring out.
- **CheckM2 always runs**, on whichever assembly comes out last, instead of only
  when Pilon ran. The `NO_CHECKM2` sentinel is retained as a guard but is no
  longer reached on the `bacterial-assembly` path.
- **Vendored modules refreshed** — `autocycler` (`48ef4ee`),
  `bacterial-assembly` (`0dc6c70`), `kraken2-classify` (`3d43a35`) and
  `assembly-qc-iden` (`3703061`). The `assembly-qc-iden` BLAST step moved from a
  `shell:` block to a `script:` block with escaped bash/awk fields; behaviour is
  unchanged.

## [0.2.0-demo.1] - 2026-07-09

Minor bump from `0.1.1-demo.1`. The headline change is a new default runtime:
the pipeline now executes in **containers** rather than conda. This changes the
behaviour of the default invocation, hence the minor bump on the `0.x` line.

> **Compatibility — minimum Nextflow raised.** The local KG exporter modules now
> use Nextflow **static typing** (`nextflow.enable.types`), a **preview feature**.
> Older Nextflow releases will fail to parse `modules/local/*.nf`, so this release
> requires **Nextflow ≥ 26.04.4** (the version it is verified against; being a
> preview, syntax/behaviour may still change in future Nextflow releases).

### Added
- **Version manifest.** NosoGraph now declares its own `manifest.version` in
  `nextflow.config` (previously only the vendored modules carried a version).
  Placed after the vendored `includeConfig` lines so a module's re-asserted
  `manifest{}` cannot clobber it.
- **Container-based execution as the default engine** (singularity), selectable
  via profiles; conda becomes opt-in (`-profile micromamba`), `none` for stubs.
- **Clinical CSV templates and expanded Cypher load templates** for the
  knowledge-graph import step.
- **Vendor-bump CI workflow** (`.github/workflows/bump-vendored-modules.yml`) to
  pull vendored Nextflow modules from the upstream monorepo via git subtree,
  with auto-resolution of conflicts in favour of upstream.
- **Demo-kit** (`example/demo-kit/`, release branch only): de-identified clinical
  + genomics CSVs with SNOMED/CBC/variant layers and demo Cypher templates.

### Changed
- **KG exporters (`KG_EXPORT` / `META_KG_EXPORT`) run on host Python** (pandas)
  instead of a conda environment; only the vendored bioinformatics tools are
  containerised.
- **KG exporter modules migrated to typed-DSL process I/O** — `nextflow.enable.types`
  with typed `: Path` inputs and `files()` outputs (`files()`, not `file()`, since
  the `kg/*.csv` output glob yields multiple files). Vendored modules are left
  untyped (owned upstream). See the compatibility note above re: minimum Nextflow.
- Vendored modules bumped from upstream (assembly-qc-iden, autocycler,
  bacterial-assembly, kraken2-classify); kraken2-classify conda pin updated.

### Fixed
- `pilon` polish step corrected in the bacterial-assembly module.
- Micromamba usage enabled in the standard profile.
- Vendor-fetch CI auth now uses a token-in-URL instead of the persisted
  `GITHUB_TOKEN`, so fetches from the separate private vendor repo no longer 404.

### Removed
- Stale root conda environment files and `docker-compose.yml`.

> **Note on the release branch.** `main` is the mainline and does **not** carry
> the demo-kit; the tagged `v0.2.0-demo.1` release lives on the `v0.2.x-demo.1`
> branch, which is `main` plus `example/demo-kit/`.

## [0.1.1-demo.1] - 2026-07-03

Demo prerelease. Metagenomics switched to the vendored `kraken2-classify`
module (single-step, in-pipeline Kraken2 classification); the epi2me-labs
`wf-metagenomics` git submodule was removed.

### Why `wf-metagenomics` was dropped

Beyond the functional simplification (two external steps + a `--meta_results`
hand-off collapsed into one in-pipeline module), `wf-metagenomics` imposed a
**constrained, incompatible toolchain** on the whole project: it ran only under
a **pinned Nextflow (v24.x)** and required **Java 17–20** — it would not run on
**Java 21+**, whose newer runtime broke the Groovy that Nextflow/the pipeline's
DSL relied on. Bringing NosoGraph up on a current JDK meant downgrading Java
back into the 17–20 window and holding Nextflow at v24 just to keep
`wf-metagenomics` working.

Replacing it with a lightweight, single-step `kraken2-classify` module (in the
same conda/container-first style as the other modules) removed that Java/Nextflow
version lock, freeing NosoGraph to track a current toolchain. The KG exporter is
unchanged — it still consumes a standard 6-column Kraken2 report.

## [0.1.0-demo.1] - 2026-07-02

Initial demo prerelease.

[Unreleased]: https://github.com/STTLab/NosoGraph/compare/v0.3.0-rc.1...develop
[0.3.0-rc.1]: https://github.com/STTLab/NosoGraph/releases/tag/v0.3.0-rc.1
[0.2.1-demo.1]: https://github.com/STTLab/NosoGraph/releases/tag/v0.2.1-demo.1
[0.2.0-demo.1]: https://github.com/STTLab/NosoGraph/releases/tag/v0.2.0-demo.1
[0.1.1-demo.1]: https://github.com/STTLab/NosoGraph/releases/tag/v0.1.1-demo.1
[0.1.0-demo.1]: https://github.com/STTLab/NosoGraph/releases/tag/v0.1.0-demo.1
