# NosoGraph

NosoGraph is a graph database schema designed for representing and integrating clinical, microbiological, and genomic data in a unified framework. Built on graph data modeling principles, it encodes entities, such as patients, specimens, microorganisms, genes, and variants as nodes, and their relationships as edges, enabling explicit and queryable connections across traditionally siloed datasets.

The schema is intended to support the construction of biomedical knowledge graphs, with a focus on infectious diseases and antimicrobial resistance (AMR). By structuring data around relationships rather than isolated records, NosoGraph enables intuitive exploration of complex questions—for example, linking patient context to microbial isolates, genomic variants, and resistance phenotypes within a single query.

This repository provides the core schema design, example data models, and practical resources for implementation using [Neo4j](https://neo4j.com/), including installation guidance, sample CSV files for data import, and example Cypher queries. NosoGraph is designed to be extensible and adaptable to different research and hospital settings, supporting use cases such as outbreak investigation, genomic epidemiology, and integrated clinical-genomic analysis.

## Knowledge Graph Design Overview

The graph is organized into three interoperable domains, each modeling a different layer of clinical–biological knowledge and linked through explicit relationships.

| ![Figure 1: An illustration of entities relationship pattern for managing bacterial whole genome sequencing data and all relevant information by NosoGraph.](./README/Images/figure_1.png?raw=true "Figure 1")
|:--
| *Figure 1:* An illustration of entities relationship pattern for managing bacterial whole genome sequencing data and all relevant information by NosoGraph. A directed arrow indicates a one-way relationship between entities, while an undirected line indicates bi-directional relationships.

1) Clinical terminology
This layer represents standardized clinical concepts using SNOMED CT, including disorders, clinical findings, situations, and morphologic abnormalities.
SNOMED provide a controlled vocabulary for patient conditions, enabling consistent representation, disease grouping, and provide point of reference to external clinical data.

2) Patient and clinical metadata
This layer stores patient metadata and care processes, including patients' information, admissions, wards, specimens, and laboratory results e.g. MICs, CBC. It captures who the patient is, when and why they were admitted, what specimens were collected, and what tests were done, when, and what are the results forming the clinical context for downstream analyses.

3) Microbiology and genomics layer
This layer represents the biological entities and analyses derived from patient specimens, including isolates, organisms, genome assemblies, genes, features, and variants identified through sequencing pipelines.

## Usage

First, clone the repository:

```bash
git clone https://github.com/STTLab/NosoGraph.git
cd NosoGraph
```

### NosoGraph pipeline

The NosoGraph sequencing pipeline supports hybrid and long-read bacterial genome assembly (Flye, Canu, Unicycler), iterative polishing (Racon, Pilon), and quality assessment (QUAST, CheckM2). It is implemented in [Nextflow](https://www.nextflow.io/) DSL2 and runs on local machines and HPC clusters (SLURM).

#### Requirements

- [Nextflow](https://www.nextflow.io/docs/latest/install.html) ≥ 26.04.4
- [Singularity / Apptainer](https://apptainer.org/) (default execution engine)
- [Conda](https://docs.conda.io/) or [Micromamba](https://mamba.readthedocs.io/en/latest/installation/micromamba-installation.html) — only if you opt into `-profile micromamba` instead of containers

Install Nextflow:

```bash
curl -s https://get.nextflow.io | bash
mv nextflow ~/bin/
```

**Execution engine.** By default the pipeline runs each process from a frozen container image (Singularity/Apptainer) — this is the reproducible path, and it is the default because unreliable Conda releases made env-solving non-reproducible. Images are pulled on first run; no manual setup is required. Every vendored module carries both a `container` and a `conda` directive, so you can still fall back to Conda with `-profile micromamba` when a container runtime is unavailable.

| `-profile` | Engine | When to use |
|---|---|---|
| _(none)_ / `standard` | Containers, local executor | Default |
| `slurm` | Containers, SLURM executor | HPC clusters |
| `micromamba` | Conda (via micromamba) | No container runtime available |
| `test` | Neither (stub only) | `-stub-run` DAG validation |

Container images live at `<container_registry>/bioinf-<tool>:<container_tag>` (default registry `ghcr.io/minaminii`, tag `latest`). Override the registry/tag with `--container_registry` / `--container_tag`, or pin `--container_tag` to an immutable digest for a locked release. Only the vendored assembly → polish → QC tooling from [bioinformatics-workflows](https://github.com/minaminii/bioinformatics-workflows) (under `modules/vendor/`) is containerised. The NosoGraph-owned CSV exporters (`report/*.py`) are plain pandas scripts. Under `-profile micromamba` they run in a small conda env built from `envs/kg_export.yaml`; under the container profiles they run on the host Python interpreter, so install their dependency with `pip install -r requirements.txt` into the environment you launch Nextflow from.

---

#### The `nosograph` command

Run the pipelines with `./nosograph` at the repo root. It is a short form of `nextflow run`
that picks the pipeline for you from its subcommand (and, for `assembly`, the assembler);
everything else goes to Nextflow unchanged.

| Command | Runs |
|---|---|
| `nosograph assembly canu` / `flye` / `unicycler` | `--pipeline bacterial-assembly --assembler <it>` |
| `nosograph assembly autocycler` | `--pipeline autocycler` with its default assemblers (`flye,miniasm,raven`) |
| `nosograph assembly autocycler,canu,flye` | `--pipeline autocycler --assemblers canu,flye` |
| `nosograph assembly autocycler --assemblers canu,flye` | The same: the stack as an option instead of in the assembler name |
| `nosograph kraken2-classify` | `--pipeline kraken2-classify` |

```bash
./nosograph assembly flye -profile micromamba \
    --sample_id sample_01 --long_reads reads.fastq.gz --outdir results --threads 16
```

To call it from anywhere, link it onto your `PATH`, e.g.
`ln -s "$PWD/nosograph" ~/.local/bin/nosograph`. Add `--dry-run` to print the `nextflow run`
command instead of running it, and see `nosograph assembly --help` for more examples.
Nextflow's own options keep one dash (`-profile`, `-resume`, `-c`); pipeline parameters take two.
`nosograph` writes Nextflow's log into the run's output folder, e.g.
`results/<sample_id>/assembly/flye/nextflow.log` (earlier runs' logs are kept as
`nextflow.log.1`, `.2`, …); `-log <file>` puts it elsewhere. Nextflow's `work/` and `.nextflow/`
(needed for `-resume`) stay in the directory you launch from.

`nextflow run main.nf --pipeline ...` still works and is what `nosograph` runs underneath.

**Installation defaults (`.env`).** To avoid typing the profile and database paths on every run, copy
[`.env.example`](.env.example) to `.env` next to the `nosograph` script (e.g.
`/opt/NosoGraph/.env`) and set them there:

```bash
profile=slurm
checkm2_db=/data/checkm2_db/CheckM2_database/uniref100.KO.1.dmnd
blast_db=/data/blast/nt
kraken2_db=/data/k2_standard
```

Each line is a pipeline parameter without its `--`, except `profile`, which sets Nextflow's
`-profile`. `nosograph` adds them to every run unless the command line sets them, and prints
which ones it added. A `-profile` on the command line replaces the default profile, and
`--<parameter> false` turns a parameter off for a single run (e.g. `--blast_db false` skips BLAST). `.env` is gitignored, so
installation paths stay out of the repository. Only `nosograph` reads it; plain `nextflow run`
does not.

---

#### Pipeline parameters

| Parameter | Description | Default |
|---|---|---|
| `--pipeline` | Pipeline to run: `bacterial-assembly`, `autocycler`, or `kraken2-classify` | `bacterial-assembly` |
| `--sample_id` | Sample identifier; every output goes under `<outdir>/<sample_id>/`, and contig IDs are namespaced with it | required |
| `--run_name` | Assembly runs: names the run's folder, `<outdir>/<sample_id>/assembly/<run_name>/`, and its assembly and contig IDs. Set it to keep two runs of the same assembler | the assembler |
| `--long_reads` | Long-read FASTQ (gzipped or uncompressed) | required |
| `--kraken2_db` | Kraken2 DB directory with `hash.k2d`/`opts.k2d`/`taxo.k2d` (required for `--pipeline kraken2-classify`) | — |
| `--kraken2_mem` | Memory request for Kraken2 (≈ DB size; raise for the full Standard DB) | `64 GB` |
| `--kraken2_memory_mapping` | Memory-map the Kraken2 DB instead of loading it into RAM, for a DB larger than the host's RAM (slower until the page cache is warm) | `false` |
| `--kraken2_mmap_mem` | Memory request for Kraken2 when `--kraken2_memory_mapping` is on | `8 GB` |
| `--kraken2_z_min` | `taxa_json` z-score cutoff; taxa below fold into an `"Other"` bucket | `-1.0` |
| `--kraken2_min_taxa` | Keep all taxa (no bucketing) when fewer than this many | `3` |
| `--read1` | Paired-end short reads R1 (required for Pilon) | — |
| `--read2` | Paired-end short reads R2 (required for Pilon) | — |
| `--assembler` | Assembler: `canu`, `flye`, or `unicycler`. Unicycler runs hybrid when `--read1`/`--read2` are given (supply both or neither), long-read-only otherwise. | required |
| `--unicycler_mode` | Unicycler bridging mode: `conservative`, `normal`, or `bold` | `normal` |
| `--tech` | Sequencing technology: `nanopore`, `nanopore-hq`, or `pacbio` | `nanopore` |
| `--genome_size` | Genome size (e.g. `5m`, `2.6g`) — required for Canu | — |
| `--outdir` | Output directory | `results` |
| `--threads` | Threads per process | `1` |
| `--racon_iter` | Racon polishing iterations | `1` |
| `--pilon_iter` | Pilon polishing iterations | `1` |
| `--checkm2_db` | Path to CheckM2 database (`uniref100.KO.1.dmnd`) | — |
| `--blast_db` | BLAST nucleotide DB prefix; enables per-contig identification (`Contig.accession`). `false` or `none` skips BLAST | — |
| `--blast_taxdb` | Folder holding `taxdb.btd`/`taxdb.bti`, for BLAST's scientific names | the `--blast_db` folder |
| `--reference` | Reference FASTA for QUAST reference-based stats (optional) | — |
| `--assemblers` | Autocycler only: comma-separated assembler stack | `flye,miniasm,raven` |
| `--subsample_count` | Autocycler only: number of read subsamples; each is assembled by every assembler | `4` |
| `--subsample_seed` | Autocycler only: seed for read subsampling | `0` |
| `--autocycler_max_failed` | Autocycler only: how many (assembler × subsample) assemblies may fail before the run stops. The count is written to `01_assembly/assembly_summary.tsv` | 20% of the total, rounded down |
| `--autocycler_allow_failed` | Autocycler only: `false` stops the run at the first failed assembly | `true` |
| `--autocycler_tmpdir` | Autocycler only: scratch folder (`$TMPDIR`) for the assembly steps. Keep the path short (Flye limits it to about 100 characters) and on a disk with room | `/tmp` |
| `--queue` | SLURM partition name (`-profile slurm` only) | — |

`nosograph assembly` sets `--pipeline` and `--assembler` from its assembler argument, so don't
pass them yourself. `--assemblers` works after `assembly autocycler` (or name the stack as
`autocycler,canu,flye`, not both); every other parameter above goes on the command line as usual.

---

#### Running locally

Hybrid assembly with Flye:

```bash
./nosograph assembly flye \
    --sample_id sample_01 \
    --long_reads reads.fastq.gz \
    --read1 sample_R1.fastq.gz \
    --read2 sample_R2.fastq.gz \
    --tech nanopore \
    --outdir results \
    --threads 16 \
    --racon_iter 2 \
    --pilon_iter 2 \
    --checkm2_db /path/to/uniref100.KO.1.dmnd
```

Every output goes under `results/<sample_id>/`, so several samples can share one `--outdir`.
An assembly run gets its own folder, `results/<sample_id>/assembly/<run_name>/`, named after
the assembler unless you set `--run_name`. This run writes to `results/sample_01/assembly/flye/`:
the assembly in `01_assembly/`, the polished assemblies in `02_polish/`, QUAST in `quast_results/`,
CheckM2 in `checkm2_results/`, and a knowledge-graph CSV bundle in `kg/` (`sample.csv`, `assembly.csv`,
`biodata_files.csv`, `contigs.csv`) ready for import into Neo4j (see
[NosoGraph knowledge graph](#nosograph-knowledge-graph)).

Long-read-only assembly with Canu:

```bash
./nosograph assembly canu \
    --sample_id sample_02 \
    --long_reads pacbio_reads.fastq.gz \
    --tech pacbio \
    --genome_size 5m \
    --outdir results \
    --threads 32
```

Hybrid assembly with Unicycler (drop `--read1`/`--read2` for a long-read-only run):

```bash
./nosograph assembly unicycler \
    --sample_id sample_04 \
    --long_reads reads.fastq.gz \
    --read1 sample_R1.fastq.gz \
    --read2 sample_R2.fastq.gz \
    --tech nanopore \
    --outdir results \
    --threads 16 \
    --checkm2_db /path/to/uniref100.KO.1.dmnd
```

Racon and Pilon still run after Unicycler by default; set `--racon_iter 0 --pilon_iter 0`
to keep Unicycler's own polished output. Unicycler has its own conda env and image
(`bioinf-unicycler`).

Multi-assembler consensus with [Autocycler](https://github.com/rrwick/Autocycler):

```bash
./nosograph assembly autocycler \
    --sample_id sample_03 \
    --long_reads reads.fastq.gz \
    --genome_size 5m \
    --outdir results \
    --threads 16 \
    --checkm2_db /path/to/uniref100.KO.1.dmnd
```

QUAST always runs on the consensus; CheckM2 and BLAST run only when `--checkm2_db` /
`--blast_db` are given. Outputs go to `results/sample_03/assembly/autocycler/` (consensus in
`01_assembly/autocycler_out/`, QC reports, and `kg/`), with `Assembly.assembler = autocycler`
and contig circularity taken from Autocycler's FASTA headers. See the
[Autocycler Tutorial](https://github.com/STTLab/NosoGraph/wiki/Autocycler-Tutorial).

Comparing assemblers on one sample: run each into the same `--outdir`, and each lands in its
own folder.

```bash
./nosograph assembly unicycler  --sample_id sample_05 --long_reads reads.fastq.gz --outdir results
./nosograph assembly autocycler --sample_id sample_05 --long_reads reads.fastq.gz --outdir results
# -> results/sample_05/assembly/unicycler/  and  results/sample_05/assembly/autocycler/
```

Their graph IDs differ too (`sample_05_unicycler` / `sample_05_autocycler`, contigs
`sample_05:unicycler:1`, …), so both can be loaded into Neo4j. Two runs of the same
assembler need different names, e.g. `./nosograph assembly autocycler,canu,flye --run_name autocycler_canu ...`.

---

#### Read identity and contaminant screening (Kraken2)

The `kraken2-classify` pipeline classifies a sample's long reads against a pre-built Kraken2
database, to estimate what the reads are and to screen for contaminants, and records the
result in the knowledge graph — in a **single** Nextflow run. The vendored
[`kraken2-classify`](modules/vendor/kraken2-classify/) module produces the Kraken2 report,
which is exported to the `kraken2/kg/` CSVs.

```bash
./nosograph kraken2-classify \
    --sample_id sample_k2 \
    --long_reads reads.fastq.gz \
    --kraken2_db /path/to/k2_standard \
    --outdir results
```

It reads the per-sample Kraken2 report (`results/sample_k2/kraken2/sample_k2.kraken2.report.txt`, filtered to
species + genus) and writes a knowledge-graph CSV bundle to
`results/sample_k2/kraken2/kg/` (`taxonomic_classification.csv`, `kraken2_reads.csv`). The input
FASTQ given to `--long_reads` is also recorded as a `BioDataFile` node. The resulting subgraph
(built on the generic `ProcessRun` pattern) is:

```mermaid
graph LR
  TC["ProcessRun:TaxonomicClassification<br/>(sample_id, taxa_json)"]
  TC -->|CLASSIFIED_FROM| F["BioDataFile {FASTQ}"]
```

The identified taxa are **not** modelled as `Organism` nodes: Kraken2 output is an untrusted,
per-run classification (produced before the curated DB is built), and it isn't meant to be
traversed in the graph. Like every analysis, the classification hangs off the data file it
consumed, not the `Sample` directly; `tc.sample_id` identifies the sample. Instead they ride along as a single JSON-string property `taxa_json`
on the `TaxonomicClassification` node — a read-set QC glance, sorted by abundance and
pre-filtered with an adaptive z-score bucket (taxa below `--kraken2_z_min` fold into an
`"Other"` row; filtering is skipped when there are fewer than `--kraken2_min_taxa` taxa).
Recover rows in Neo4j Browser with `apoc.convert.fromJsonList`.

Import these CSVs with **LOAD DATA** steps `17`–`18`, then run the **QUERIES → Read identity per
sample (Kraken2)** template (unpacks `taxa_json`; see [NosoGraph knowledge graph](#nosograph-knowledge-graph)).

---

#### Running on SLURM

Add `-profile slurm` to submit each process as an independent SLURM job. Specify your partition with `--queue`:

```bash
./nosograph assembly flye \
    -profile slurm \
    --queue normal \
    --sample_id sample_01 \
    --long_reads reads.fastq.gz \
    --tech nanopore \
    --outdir results \
    --threads 16 \
    --racon_iter 2 \
    --pilon_iter 1 \
    --checkm2_db /path/to/uniref100.KO.1.dmnd
```

Default resource allocations per process label (adjustable in `modules/vendor/bacterial-assembly/nextflow.config`):

| Process | CPUs | Memory | Time |
|---|---|---|---|
| Assembly (Flye) | `--threads` | 32 GB | 24 h |
| Assembly (Canu) | `--threads` | 32 GB | 24 h |
| Assembly (Unicycler) | `--threads` | 32 GB | 24 h |
| Racon iteration | `--threads` | 32 GB | 24 h |
| Pilon iteration | `--threads` | 28 GB | 12 h |
| CheckM2 | `--threads` | 32 GB | 12 h |

To resume a run after a failure:

```bash
./nosograph assembly flye -profile slurm -resume ...
```

---

#### Validating pipeline wiring (no data required)

Use `-stub-run` with `-profile test` to verify the full DAG compiles and all process connections are correct without needing real input files, containers, or conda environments:

```bash
./nosograph assembly canu -stub-run -profile test \
    --sample_id sample_01 \
    --tech pacbio \
    --genome_size 5m \
    --long_reads dummy.fastq.gz \
    --read1 dummy_R1.fastq.gz \
    --read2 dummy_R2.fastq.gz \
    --racon_iter 2 \
    --pilon_iter 2 \
    --checkm2_db dummy.dmnd \
    --outdir /tmp/nf_test
```

Expected output:

```
[PROCESS] BACTERIAL_ASSEMBLY:ASSEMBLY_CANU (1)
[PROCESS] BACTERIAL_ASSEMBLY:RACON_POLISH (1)
[PROCESS] BACTERIAL_ASSEMBLY:PILON_POLISH (1)
[PROCESS] ASSEMBLY_QC:QUAST (1)
[PROCESS] BACTERIAL_ASSEMBLY:CHECKM2 (1)
[PROCESS] KG_EXPORT (sample_01)

[SUCCESS] completed=6 failed=0 cached=0
```

The `-profile test` flag disables both the container and conda engines so the stub runs locally without any tools installed. Input file paths are not checked for existence in stub mode — any placeholder string works.

### NosoGraph knowledge graph

This repository provides:

- A conceptual schema defining node labels, relationship types, and data domains
- Example CSV files for data import ([`example/csv/`](./example/csv))
- A single importable loader artefact — [`assets/nosograph_cypher_templates.csv`](./assets/nosograph_cypher_templates.csv) — a Neo4j Browser saved-queries file with the constraints, idempotent `LOAD CSV` import queries, and example analytical queries
- Per-sample knowledge-graph exporters that the pipelines run to write `kg/` CSVs next to the outputs they describe — `report/kg_export.py` (assembly, to `<outdir>/<sample_id>/assembly/<run_name>/kg/`) and `report/kraken2_kg_export.py` (Kraken2 read identity and contaminant screening, to `<outdir>/<sample_id>/kraken2/kg/`)
- Guidance for setting up Neo4j as a working environment

Users can adopt the schema as a starting point, extend it to fit their specific use cases, and integrate it with custom pipelines or applications as needed.

We recommend checking out the example directory to get started.

It is important to note that, **NosoGraph is not a database management system (DBMS)** and does not provide a complete software platform for data ingestion, storage, or analysis. Instead, it defines a blueprint outlining structured conceptual model that guides how clinical, microbiological, and genomic data should be organized and linked within a graph database. The implementation of the underlying infrastructure (e.g., data pipelines, deployment environment, access control, and application interfaces) is intentionally out of scope of this repository. Users are expected to adapt the schema to their own systems and integrate it with existing workflows or tools.

We recommend using Neo4j as the platform offers an intuitive desktop interface, providing ease-of-use for general users and a mature ecosystem for graph-based development.

> [info]
> **Disclaimer:** This project is not affiliated with, endorsed by, or sponsored by Neo4j, Inc. “Neo4j” and related trademarks are the property of Neo4j, Inc. All references to Neo4j within this repository are for informational and implementation purposes only.

### Quick Start (Neo4j Desktop)

#### 1. Install Neo4j Desktop

Download and install Neo4j Desktop from:

[https://neo4j.com/download/](https://neo4j.com/download/)

Follow instructions to download, install, and launch the application.

#### 2. Create a New Database

1. Choose "Local instances" on the sidebar menu
2. Click "Create instance"
3. Fill instance details according to instructions.
4. Set a database name (e.g., nosograph-db)
5. Set a password and store it securely
6. Click “Create”.
7. Connect to the instance through "Query" or "Explore" menu

#### 3. Prepare Data Import

CSV files are loaded from the instance's **import directory**, found in the instances list on the
connection screen, e.g. `Path: C:\Users\<username>\.Neo4jDesktop2\Data\dbmss\dbms-<instance-id>\import`.

Copy both sources into that import directory:

1. The hand-authored clinical CSVs from [`example/csv/`](./example/csv) (`Departments.csv`, `Wards.csv`,
   `Patients.csv`, `Admissions.csv`, `Antibiotic.csv`, `Specimens.csv`, `Samples.csv`, `Organisms.csv`,
   `ReferenceGenomes.csv`, `LabResults.csv`, `SNPs.csv`) — copy them to the import-directory **root**.
2. For each sequenced sample, the pipeline-produced `kg/` directories — copy
   `<outdir>/<sample_id>/assembly/<run_name>/kg/` so it sits at
   `<import>/<sample_id>/assembly/<run_name>/kg/`, and `<outdir>/<sample_id>/kraken2/kg/` to
   `<import>/<sample_id>/kraken2/kg/`. Copying the whole `<outdir>/<sample_id>/` folder works too.

#### 4. Load with the bundled Cypher templates

This repository ships no programmatic loader — the only loader artefact is the saved-queries file
[`assets/nosograph_cypher_templates.csv`](./assets/nosograph_cypher_templates.csv).

1. In Neo4j Browser, open the **Favorites** sidebar → **Import Cypher queries** and select
   `assets/nosograph_cypher_templates.csv`. The queries appear under a **NosoGraph** folder
   (`SETUP` / `LOAD DATA` / `QUERIES` / `UTILITIES`).
2. Run **SETUP → Create Constraints** once.
3. Run the **LOAD DATA** queries in order. For the per-sample assembly loads (`10`–`15`),
   replace `<sample_id>` and `<run_name>` in the `file:///<sample_id>/assembly/<run_name>/kg/...`
   paths; repeat them for each assembly run you want in the graph. For Kraken2 samples
   (`17`–`18`), replace `<sample_id>` in `file:///<sample_id>/kraken2/kg/...`.
4. Each load is idempotent (`MERGE`, `IN TRANSACTIONS OF 500 ROWS`), so re-running is safe.

The node labels, properties, and relationships these templates create match the canonical NosoGraph
graph schema, so a manual load yields the same structure as the interface library's ingest.

#### 5. Explore the Graph

From the **QUERIES** folder (or the Query editor) you can:

- Run the example analytical queries (node counts, the Patient→Specimen→Sample→Assembly→Contig spine,
  AMR susceptibility summary, shared-contig clonality clusters, variants per gene)
- Visualize relationships interactively and expand nodes (double-click)

## Development

| Branch | Role |
|---|---|
| `feat/…`, `fix/…`, `docs/…` | Short-lived work branches, cut from `develop`; merged (or PR'd) back into `develop` |
| `develop` | Integration branch; reaches `main` by pull request |
| `main` | Stable branch; every version tag (`vMAJOR.MINOR.PATCH[-suffix.N]`, GPG-signed) is cut here |

Demo builds ship the gold demo-kit as a GitHub Release asset (`nosograph-demo-kit-<tag>.tar.gz` + `.sha256`),
not on a branch. See the [Changelog](https://github.com/STTLab/NosoGraph/wiki/Changelog) for release history.

## Acknowledgement

This work was supported by the following funding bodies:

- The Fundamental Fund 2025, Chiang Mai University, Chaing Mai, Thailand (Grant number: 214458).
- The Faculty of Medicine Research Fund, Chiang Mai University (Grant No. 099-2563)
- Support the Children Foundation, Chiang Mai, Thailand.

---

## Citation

Wattanasombat S, Tongjai S. NosoGraph: assembly pipeline and Neo4j knowledge graph for integrating clinical, microbial, and genomic data [computer software]. GitHub; 2026. Available from: https://github.com/STTLab/NosoGraph


## STTLab Members

- Sara Wattanasobat
- Siripong Tongjai (PI)

Department of Microbiology, Faculty of Medicine, Chiang Mai University, Chiang Mai, 50200 Thailand
