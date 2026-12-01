#!/usr/bin/env python3
# Copyright (c) 2026 Sara Wattanasombat
# SPDX-License-Identifier: MPL-2.0
#
# This Source Code Form is subject to the terms of the
# Mozilla Public License, v. 2.0. If a copy of the MPL
# was not distributed with this file, You can obtain one at
# https://mozilla.org/MPL/2.0/
"""Write a NosoGraph Run Manifest (v1.1) for one Autocycler run.

The manifest follows nosograph-py's ``RunManifest`` (``docs/MANIFEST.md``). It declares
one ``autocycler_consensus`` artifact per sample, carrying the whole lineage:

    source reads -> subsamples -> (assembler x subsample) assemblies -> consensus

with per-contig records for every sub-assembly and for the consensus. Failed
assemblies are listed too (``status: failed``). The seed and the assembly counts are
on the artifact and on the matching ``pipeline_run.processes`` entries.

Contig fields follow NosoGraph's KG export (``report/kg_export.py``):
  - ``contig_id`` is ``{sample}:{run}:{name}``, or ``{sample}:{run}:{assembly}:{name}``
    for a sub-assembly;
  - ``sequence_hash`` is the md5 of the raw sequence (nosograph ``hash_sequence``).

Stdlib only, so it runs in the autocycler env/container without extra dependencies.
All paths in the manifest are relative to the manifest's own directory.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

MANIFEST_VERSION = "1.1"

#: Assemblers whose FASTA headers tag circular contigs with ``circular=true`` and leave
#: the tag off linear ones, so a missing tag means linear. Checked against real output
#: from the default stack: flye (``contig_1 circular=true depth=29``) and miniasm
#: (``utg000002c circular=true depth=…``). Autocycler's consensus is explicit
#: (``circular=true|false``). Raven (``LN:i: RC:i: XO:i:``) and any other assembler
#: carry no circularity, so a missing tag stays unknown (null).
CIRCULAR_TAGGING = {"flye", "miniasm", "autocycler"}

#: Version command per tool (best effort; first output line, or null on failure).
VERSION_CMDS = {
    "autocycler": ["autocycler", "--version"],
    "flye": ["flye", "--version"],
    "raven": ["raven", "--version"],
    "miniasm": ["miniasm", "-V"],
    "canu": ["canu", "-version"],
    "plassembler": ["plassembler", "--version"],
}

#: SAM-style optional field, e.g. raven's ``LN:i:5404126``.
SAM_TAG = re.compile(r"^([A-Za-z][A-Za-z0-9]):([AifZHB]):(.*)$")


def tool_version(tool: str) -> str | None:
    cmd = VERSION_CMDS.get(tool, [tool, "--version"])
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    lines = (res.stdout.strip() or res.stderr.strip()).splitlines()
    return lines[0].strip() if res.returncode == 0 and lines else None


def read_fasta(path: Path):
    """Yield ``(header, sequence)``. The sequence keeps its case; line breaks are joined."""
    header, chunks = None, []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\r\n")
            if line.startswith(">"):
                if header is not None:
                    yield header, "".join(chunks)
                header, chunks = line[1:], []
            elif header is not None:
                chunks.append(line.strip())
    if header is not None:
        yield header, "".join(chunks)


def parse_header(header: str) -> tuple[str, dict]:
    """Split a header into its name and a tag dict (``key=value`` and ``TAG:T:value``)."""
    tokens = header.split()
    name = tokens[0] if tokens else ""
    attrs: dict[str, str] = {}
    for tok in tokens[1:]:
        m = SAM_TAG.match(tok)
        if m:
            attrs[m.group(1)] = m.group(3)
        elif "=" in tok:
            k, v = tok.split("=", 1)
            attrs[k] = v
    return name, attrs


def _number(v: str | None):
    if v is None:
        return None
    try:
        f = float(v)
    except ValueError:
        return None
    return int(f) if f.is_integer() and "." not in v else f


def contig_records(fasta: Path, assembler: str, id_prefix: str) -> list[dict]:
    records = []
    for header, seq in read_fasta(fasta):
        name, attrs = parse_header(header)
        circ = attrs.get("circular", "").lower()
        if circ in ("true", "false"):
            is_circular = circ == "true"
        else:
            is_circular = False if assembler in CIRCULAR_TAGGING else None
        records.append({
            "contig_id": f"{id_prefix}:{name}",
            "name": name,
            "length": len(seq),
            "coverage": _number(attrs.get("depth")),
            "is_circular": is_circular,
            "sequence_hash": hashlib.md5(seq.encode()).hexdigest(),
            "hash_algorithm": "md5",
            "attributes": attrs,
        })
    return records


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def build(meta: dict, assemblies_dir: Path, consensus_fasta: Path) -> dict:
    sample, run = meta["sample_id"], meta["run_name"]
    layout = meta["layout"]
    counts = meta["counts"]
    assemblers = meta["assemblers"]
    run_info = meta["run"]
    container = run_info.get("container") if run_info.get("container_engine") else None

    autocycler_version = tool_version("autocycler")
    assembler_versions = {a: tool_version(a) for a in assemblers}

    subsamples = []
    for sid in meta["subsample_ids"]:
        assemblies = []
        for asm in assemblers:
            name = f"{asm}_{sid}"
            fasta = assemblies_dir / f"{name}.fasta"
            ok = fasta.is_file() and fasta.stat().st_size > 0
            assemblies.append({
                "assembly_id": f"{sample}_{run}_{name}",
                "name": name,
                "assembler": asm,
                "assembler_version": assembler_versions.get(asm),
                "status": "succeeded" if ok else "failed",
                "path": f"{layout['assemblies_dir']}/{name}.fasta" if ok else None,
                "fasta_sha256": sha256(fasta) if ok else None,
                "contigs": contig_records(fasta, asm, f"{sample}:{run}:{name}") if ok else [],
            })
        subsamples.append({
            "id": sid,
            "path": f"{layout['subsamples_dir']}/sample_{sid}.fastq",
            "seed": meta["subsample_seed"],
            "assemblies": assemblies,
        })

    reads_uri = meta["source_reads"]
    artifact = {
        "type": "autocycler_consensus",
        "assembly_id": f"{sample}_{run}",
        "assembler": "autocycler",
        "tool": "autocycler",
        "tool_version": autocycler_version,
        "produced_by": "AUTOCYCLER_COMBINE",
        "fasta": layout["consensus_fasta"],
        "fasta_sha256": sha256(consensus_fasta),
        "gfa": layout["consensus_gfa"],
        "summary": layout["summary"],
        "contigs": contig_records(consensus_fasta, "autocycler", f"{sample}:{run}"),
        "source_reads": {
            "uri": reads_uri,
            "file_type": "FASTQ",
            "compressed": reads_uri.endswith(".gz"),
        },
        "subsampling": {
            "seed": meta["subsample_seed"],
            "count": meta["subsample_count"],
            "genome_size": meta["genome_size"],
            "genome_size_source": meta["genome_size_source"],
        },
        "assembly_counts": counts,
        "subsamples": subsamples,
    }

    def proc(pid, stage, nxt, **extra):
        entry = {"id": pid, "stage": stage, "tool": "autocycler", "version": autocycler_version}
        if container:
            entry["container"] = container
        entry.update(extra)
        entry["next"] = nxt
        return entry

    processes = []
    if meta["genome_size_source"] == "estimated":
        processes.append(proc("AUTOCYCLER_EST_GENOMESIZE", "genome_size", ["AUTOCYCLER_SUBSAMPLE"],
                              genome_size=meta["genome_size"]))
    processes += [
        proc("AUTOCYCLER_SUBSAMPLE", "subsampling", ["AUTOCYCLER_ASSEMBLE"],
             seed=meta["subsample_seed"], count=meta["subsample_count"]),
        proc("AUTOCYCLER_ASSEMBLE", "assembly", ["AUTOCYCLER_COMPRESS"],
             assemblers=assembler_versions, **counts),
        proc("AUTOCYCLER_COMPRESS", "consensus", ["AUTOCYCLER_CLUSTER"]),
        proc("AUTOCYCLER_CLUSTER", "consensus", ["AUTOCYCLER_TRIM_RESOLVE"]),
        proc("AUTOCYCLER_TRIM_RESOLVE", "consensus", ["AUTOCYCLER_COMBINE"]),
        proc("AUTOCYCLER_COMBINE", "consensus", [], produces="autocycler_consensus"),
    ]

    pipeline_run = {
        "run_id": run_info["session_id"],
        "engine": {"name": "nextflow", "version": run_info.get("nextflow_version")},
        "pipeline": meta["pipeline"],
        "command_line": run_info.get("command_line"),
        "profile": run_info.get("profile"),
        "started_at": run_info.get("started_at"),
        "processes": processes,
    }
    if meta.get("wrapper"):
        pipeline_run["wrapper"] = meta["wrapper"]

    return {
        "manifest_version": MANIFEST_VERSION,
        "producer": {
            "name": meta["pipeline"]["name"],
            "version": meta["pipeline"].get("version"),
            "run_id": run_info["session_id"],
        },
        "samples": [{"sample_id": sample, "artifacts": [artifact]}],
        "pipeline_run": pipeline_run,
    }


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--meta", required=True, type=Path, help="run metadata JSON (built by main.nf)")
    ap.add_argument("--assemblies-dir", required=True, type=Path)
    ap.add_argument("--consensus-fasta", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    args = ap.parse_args()

    meta = json.loads(args.meta.read_text(encoding="utf-8"))
    manifest = build(meta, args.assemblies_dir, args.consensus_fasta)
    args.out.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
