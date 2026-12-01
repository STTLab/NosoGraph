/*
 * Copyright (c) 2026 Sara Wattanasombat
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the
 * Mozilla Public License, v. 2.0. If a copy of the MPL
 * was not distributed with this file, You can obtain one at
 * https://mozilla.org/MPL/2.0/
 */
process AUTOCYCLER_ASSEMBLE {
    // One assembly per (assembler, subsample) combination, via `autocycler helper`.
    label 'autocycler_assembly'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    publishDir "${params.outdir}/01_assembly/assemblies", mode: 'copy'

    input:
    tuple val(assembler), path(sample), val(genome_size)

    // Optional: Autocycler is built to tolerate a few missing input assemblies, so one
    // failed (assembler x subsample) job must not take the whole sample down. The
    // workflow counts what came out and stops before COMPRESS if too few did
    // (more than --autocycler_max_failed failures).
    output:
    path "${assembler}_${id}.fasta", optional: true

    script:
    id = sample.baseName.replaceAll(/^sample_/, '')
    def allow_failed = params.autocycler_allow_failed.toString().toLowerCase() != 'false'
    """
    # Force a short, writable \$TMPDIR (--autocycler_tmpdir, default /tmp). `autocycler
    # helper` builds scratch there, and flye's multiprocessing.Manager() opens an AF_UNIX
    # socket under it (path capped at ~108 chars, so the long Nextflow workdir overflows).
    # Also avoids a read-only inherited host TMPDIR.
    export TMPDIR=${params.autocycler_tmpdir}
    mkdir -p "\$TMPDIR"

    out=${assembler}_${id}.fasta
    rc=0
    autocycler helper ${assembler} \\
        --reads ${sample} \\
        --out_prefix ${assembler}_${id} \\
        --genome_size ${genome_size} \\
        --threads ${params.threads} || rc=\$?

    # Killed by a signal (137 = OOM kill, etc.): hand the status to Nextflow so the
    # errorStrategy can retry with more memory instead of silently dropping the assembly.
    if (( rc > 128 )); then
        echo "ERROR: \$out: autocycler helper was killed (exit \$rc)" >&2
        exit \$rc
    fi

    # Any other failure, incl. the common case where helper exits 0 but writes nothing
    # (e.g. minipolish: "Racon produced an empty output" on a one-read unitig).
    if (( rc != 0 )) || [[ ! -s \$out ]]; then
        rm -f \$out
        echo "WARN: \$out: ${assembler} produced no assembly for subsample ${id} (autocycler helper exit \$rc)" >&2
        if [[ "${allow_failed}" != "true" ]]; then
            echo "ERROR: --autocycler_allow_failed is false; failing the task" >&2
            exit 1
        fi
    fi
    """

    stub:
    id = sample.baseName.replaceAll(/^sample_/, '')
    """
    touch ${assembler}_${id}.fasta
    """
}

process AUTOCYCLER_COMPRESS {
    // Compress all input assemblies into a unitig graph.
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler

    input:
    path 'assemblies/*'

    output:
    path 'autocycler_out'

    script:
    """
    autocycler compress -i assemblies -a autocycler_out
    """

    stub:
    """
    mkdir -p autocycler_out
    touch autocycler_out/input_assemblies.gfa
    """
}

process AUTOCYCLER_CLUSTER {
    // Cluster the contigs into putative genomic units (qc_pass clusters).
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    // Writes into the directory it receives as input, which bumps that dir's mtime; with
    // the default 'standard' cache (path+size+mtime) every -resume would then re-run this
    // step and everything after it. 'lenient' (path+size) keeps the cache hit.
    cache 'lenient'

    input:
    path autocycler_out

    output:
    path 'autocycler_out', emit: dir
    path 'autocycler_out/clustering/qc_pass/cluster_*', emit: clusters

    script:
    """
    autocycler cluster -a autocycler_out
    """

    stub:
    """
    mkdir -p autocycler_out/clustering/qc_pass/cluster_001
    mkdir -p autocycler_out/clustering/qc_pass/cluster_002
    """
}

process AUTOCYCLER_TRIM_RESOLVE {
    // Trim and resolve a single cluster; emit its final GFA renamed to the cluster id
    // so the collected GFAs don't collide on staging.
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    // Writes into the directory it receives as input, which bumps that dir's mtime; with
    // the default 'standard' cache (path+size+mtime) every -resume would then re-run this
    // step and everything after it. 'lenient' (path+size) keeps the cache hit.
    cache 'lenient'

    input:
    path cluster

    output:
    path "${cluster}.gfa"

    script:
    """
    autocycler trim -c ${cluster}
    autocycler resolve -c ${cluster}
    cp ${cluster}/5_final.gfa ${cluster}.gfa
    """

    stub:
    """
    touch ${cluster}.gfa
    """
}

process AUTOCYCLER_COMBINE {
    // Combine the resolved clusters into the final consensus assembly.
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    // Writes into the directory it receives as input, which bumps that dir's mtime; with
    // the default 'standard' cache (path+size+mtime) every -resume would then re-run this
    // step and everything after it. 'lenient' (path+size) keeps the cache hit.
    cache 'lenient'
    publishDir "${params.outdir}/01_assembly", mode: 'copy'

    input:
    path autocycler_out
    path final_gfas

    output:
    path "${autocycler_out}/consensus_assembly.fasta", emit: fasta
    path "${autocycler_out}/consensus_assembly.gfa",   emit: gfa

    script:
    """
    autocycler combine -a ${autocycler_out} -i ${final_gfas}
    """

    stub:
    """
    touch ${autocycler_out}/consensus_assembly.fasta
    touch ${autocycler_out}/consensus_assembly.gfa
    """
}
