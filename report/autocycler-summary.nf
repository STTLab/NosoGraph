/*
 * Copyright (c) 2026 Sara Wattanasombat
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the
 * Mozilla Public License, v. 2.0. If a copy of the MPL
 * was not distributed with this file, You can obtain one at
 * https://mozilla.org/MPL/2.0/
 */
process AUTOCYCLER_SUMMARY {
    // Publish the (assembler x subsample) tally as 01_assembly/assembly_summary.tsv. A
    // process (not collectFile/storeDir) so a wrapper pipeline can re-route it per sample
    // with `withName: 'AUTOCYCLER_SUMMARY' { publishDir = ... }`, like every other step.
    label 'autocycler'
    conda "${moduleDir}/../conda/autocycler.yaml"
    container params.images.autocycler
    publishDir "${params.outdir}/01_assembly", mode: 'copy'

    input:
    val summary     // TSV text: header + one row (built by tallyAssemblies in main.nf)

    output:
    path 'assembly_summary.tsv', emit: summary

    script:
    """
    cat > assembly_summary.tsv <<'AUTOCYCLER_SUMMARY_EOF'
${summary.trim()}
AUTOCYCLER_SUMMARY_EOF
    """

    stub:
    """
    printf 'expected\\tsucceeded\\tfailed\\tmax_failed\\tmissing\\n' > assembly_summary.tsv
    """
}
