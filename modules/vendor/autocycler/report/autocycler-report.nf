/*
 * Copyright (c) 2026 Sara Wattanasombat
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the
 * Mozilla Public License, v. 2.0. If a copy of the MPL
 * was not distributed with this file, You can obtain one at
 * https://mozilla.org/MPL/2.0/
 */
process AUTOCYCLER_REPORT {
    // Write the NosoGraph Run Manifest (manifest.json, v1.1) for this run: one
    // `autocycler_consensus` artifact with the full lineage (reads -> subsamples ->
    // assemblies -> consensus, with contigs) plus pipeline_run provenance. Published at
    // the module's output root; all manifest paths are relative to it. A wrapper that
    // publishes per sample re-routes it with `withName: 'AUTOCYCLER_REPORT'`.
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    publishDir "${params.outdir}", mode: 'copy'

    input:
    path 'assemblies/*'                          // the successful (assembler x subsample) FASTAs
    path consensus_fasta, stageAs: 'consensus/*'
    val meta                                     // JSON text built by buildManifestMeta() in main.nf
    path script                                  // report/autocycler_manifest.py (staged: works when vendored)

    output:
    path 'manifest.json', emit: manifest

    script:
    """
    cat > meta.json <<'AUTOCYCLER_META_EOF'
${meta}
AUTOCYCLER_META_EOF
    python3 ${script} \\
        --meta meta.json \\
        --assemblies-dir assemblies \\
        --consensus-fasta ${consensus_fasta} \\
        --out manifest.json
    """

    stub:
    """
    cat > manifest.json <<'AUTOCYCLER_STUB_EOF'
{"manifest_version": "1.1", "producer": {"name": "autocycler", "version": "stub"},
 "samples": [{"sample_id": "stub", "artifacts": [{"type": "autocycler_consensus"}]}]}
AUTOCYCLER_STUB_EOF
    """
}
