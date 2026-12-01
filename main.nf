/*
 * Copyright (c) 2026 Sara Wattanasombat
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the
 * Mozilla Public License, v. 2.0. If a copy of the MPL
 * was not distributed with this file, You can obtain one at
 * https://mozilla.org/MPL/2.0/
 */
nextflow.enable.dsl=2

include { AUTOCYCLER_EST_GENOMESIZE } from './helper/autocycler-est-genome-size.nf'
include { AUTOCYCLER_SUBSAMPLE }      from './pre-process/autocycler-subsample.nf'
include { AUTOCYCLER_ASSEMBLE
          AUTOCYCLER_COMPRESS
          AUTOCYCLER_CLUSTER
          AUTOCYCLER_TRIM_RESOLVE
          AUTOCYCLER_COMBINE }        from './assembly/autocycler.nf'
include { AUTOCYCLER_SUMMARY }        from './report/autocycler-summary.nf'
include { AUTOCYCLER_REPORT }         from './report/autocycler-report.nf'

// Module version recorded in manifest.json. Keep in sync with manifest.version in
// nextflow.config. It's repeated here because a wrapper pipeline (e.g. NosoGraph) sets
// its own workflow.manifest, which would hide the module's.
def moduleVersion() {
    return '0.2.0'
}

// Maximum number of failed (assembler x subsample) assemblies tolerated before COMPRESS:
// --autocycler_max_failed, else 20% of the expected count, rounded down (so at least 80%
// must succeed; 4 subsamples x 3 assemblers = 12 -> at most 2 failed). Integer maths, so
// no float rounding surprises. An explicit 0 is honoured (null-check, not truthiness).
def maxFailed(int expected) {
    def v = params.autocycler_max_failed
    return v != null ? (v as int) : (expected * 20).intdiv(100)
}

// Compare the assemblies that came out against the expected (assembler x subsample)
// names. Returns [files, summary, counts]: summary is a one-row TSV for the published dir,
// counts the same figures as a map (for manifest.json).
def tallyAssemblies(List files, List expected) {
    def max_failed = maxFailed(expected.size())
    def got        = files.collect { f -> f.baseName } as Set
    def missing    = expected.findAll { name -> !(name in got) }.sort()
    def counts     = "${files.size()}/${expected.size()} assemblies succeeded, ${missing.size()} failed (max ${max_failed} allowed)"
    if (missing.size() > max_failed) {
        error "Autocycler: too many failed assemblies: ${counts}; missing: ${missing.join(', ')}"
    }
    if (missing) {
        log.warn "Autocycler: ${counts}; continuing without: ${missing.join(', ')}"
    } else {
        log.info "Autocycler: ${counts}"
    }
    def summary = "expected\tsucceeded\tfailed\tmax_failed\tmissing\n" +
                  "${expected.size()}\t${files.size()}\t${missing.size()}\t${max_failed}\t${missing.join(',')}\n"
    def tally = [
        expected:   expected.size(),
        succeeded:  files.size(),
        failed:     missing.size(),
        max_failed: max_failed,
        missing:    missing.collect { name -> name.toString() },
    ]
    return [files, summary.toString(), tally]
}

// Run metadata for report/autocycler_manifest.py, as a JSON string. The layout paths are
// relative to the module output root (where manifest.json is published) and mirror the
// processes' publishDir + output paths. A wrapper that re-routes publishDir must keep
// these suffixes (NosoGraph does: <sample>/assembly/<run_name>/01_assembly/...).
def buildManifestMeta(reads, genome_size, List subsample_ids, Map counts) {
    def reads_path = reads.toString()
    def sample_id  = params.sample_id ?: reads.name.replaceAll(/\.(fastq|fq)(\.gz)?$/, '')
    def wrapper    = workflow.manifest.name && workflow.manifest.name != 'autocycler'
        ? [name: workflow.manifest.name, version: workflow.manifest.version]
        : null
    def meta = [
        sample_id:          sample_id.toString(),
        run_name:           (params.run_name ?: 'autocycler').toString(),
        source_reads:       reads_path,
        assemblers:         params.assemblers.tokenize(',').collect { a -> a.trim() },
        subsample_ids:      subsample_ids.collect { sid -> sid.toString() }.sort(),
        subsample_seed:     params.subsample_seed as int,
        subsample_count:    params.subsample_count as int,
        genome_size:        genome_size.toString(),
        genome_size_source: params.genome_size ? 'param' : 'estimated',
        counts:             counts,
        layout: [
            assemblies_dir:  '01_assembly/assemblies',
            subsamples_dir:  '01_assembly/subsampled_reads/subsampled_reads',
            consensus_fasta: '01_assembly/autocycler_out/consensus_assembly.fasta',
            consensus_gfa:   '01_assembly/autocycler_out/consensus_assembly.gfa',
            summary:         '01_assembly/assembly_summary.tsv',
        ],
        pipeline: [
            name:     'autocycler',
            version:  moduleVersion(),
            revision: workflow.commitId,
            url:      'https://github.com/minaminii/bioinformatics-workflows/tree/main/nextflow/modules/autocycler',
        ],
        wrapper: wrapper,
        run: [
            session_id:       workflow.sessionId.toString(),
            command_line:     workflow.commandLine,
            profile:          workflow.profile,
            started_at:       workflow.start.toString(),
            nextflow_version: nextflow.version.toString(),
            container_engine: workflow.containerEngine,
            container:        params.images.autocycler,
        ],
    ]
    return groovy.json.JsonOutput.toJson(meta)
}

// Composable core: takes a long-reads channel, emits the consensus assembly.
workflow AUTOCYCLER {
    take:
        long_reads_ch

    main:
        // --- Genome size: use the override, else estimate from the reads ---
        genome_size_ch = params.genome_size
            ? channel.value(params.genome_size as String)
            : AUTOCYCLER_EST_GENOMESIZE(long_reads_ch).map { item -> item.trim() }

        // --- Subsample, then fan one channel item out per subsample file ---
        samples_ch = AUTOCYCLER_SUBSAMPLE(
                         long_reads_ch.combine(genome_size_ch)
                     ).flatten()

        // --- Assemble every (assembler, subsample) combination in parallel ---
        assemblers_ch = channel.fromList(params.assemblers.tokenize(','))
        combos_ch     = assemblers_ch.combine(samples_ch).combine(genome_size_ch)
                        // -> tuple(assembler, sample, genome_size)
        // A failed job emits nothing (optional output), so count what came out against
        // the expected names and stop here, with a clear message, if too few succeeded.
        // toList() (not collect()) so zero successes still reaches the check.
        expected_ch = combos_ch
            .map { assembler, sample, _genome_size ->
                "${assembler}_${sample.baseName.replaceAll(/^sample_/, '')}".toString()
            }
            .toList()
        tally_ch = AUTOCYCLER_ASSEMBLE(combos_ch).toList()
            .map { files -> [files] }
            .combine(expected_ch.map { names -> [names] })
            .map { files, names -> tallyAssemblies(files, names) }
        assemblies_ch = tally_ch.map { files, _summary, _counts -> files }

        // Keep the N/expected count next to the consensus, so an assembly built from fewer
        // inputs is visible after the run. A process (not collectFile/storeDir) so a
        // wrapper can re-route it per sample via publishDir.
        AUTOCYCLER_SUMMARY(tally_ch.map { _files, summary, _counts -> summary })

        // --- Compress + cluster; cluster count is only known at runtime ---
        clustered = AUTOCYCLER_CLUSTER(AUTOCYCLER_COMPRESS(assemblies_ch))

        // --- Trim/resolve each cluster in parallel, then gather the final GFAs ---
        gfas_ch = AUTOCYCLER_TRIM_RESOLVE(clustered.clusters.flatten()).collect()

        // --- Combine into the consensus assembly ---
        AUTOCYCLER_COMBINE(clustered.dir, gfas_ch)

        // --- Run manifest (NosoGraph RunManifest v1.1) with the full lineage ---
        subsample_ids_ch = samples_ch
            .map { sample -> sample.baseName.replaceAll(/^sample_/, '') }
            .toList()
        meta_ch = long_reads_ch
            .combine(genome_size_ch)
            .combine(subsample_ids_ch.map { ids -> [ids] })
            .combine(tally_ch.map { _files, _summary, counts -> [counts] })
            .map { reads, genome_size, ids, counts -> buildManifestMeta(reads, genome_size, ids, counts) }
        AUTOCYCLER_REPORT(
            assemblies_ch,
            AUTOCYCLER_COMBINE.out.fasta,
            meta_ch,
            file("${moduleDir}/report/autocycler_manifest.py"),
        )

    emit:
        consensus = AUTOCYCLER_COMBINE.out.fasta
        summary   = AUTOCYCLER_SUMMARY.out.summary
        manifest  = AUTOCYCLER_REPORT.out.manifest
}

// Entry wrapper: reads params, builds the long-reads channel, runs the core.
workflow AUTO_AUTOCYCLER {
    if (!params.long_reads) error "Missing required param: --long_reads"
    def expected = params.assemblers.tokenize(',').size() * (params.subsample_count as int)
    if (params.autocycler_max_failed != null) {
        def mf = params.autocycler_max_failed as int
        if (mf < 0 || mf >= expected) {
            error "--autocycler_max_failed must be between 0 and ${expected - 1} (this run makes ${expected} assemblies: assemblers x subsample_count); got ${params.autocycler_max_failed}"
        }
    }
    AUTOCYCLER(channel.fromPath(params.long_reads, checkIfExists: false))
}

// Default entry so the module runs standalone:
//   nextflow run modules/autocycler --long_reads <reads>
workflow {
    AUTO_AUTOCYCLER()
}
