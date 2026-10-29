# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""Compliance matrix of Open1553 with MIL-STD-1553B and ECSS-E-ST-50-13C.

Usage: python tools/compliance.py [--check]
Reads the requirement traceability matrix of docs/architecture.md (section 10: table 10.1 MIL-STD-1553B, table 10.2
ECSS-E-ST-50-13C), the requirements of every hdl/<module>/docs/specification.md (ID and clauses in the last cell, for
example "MIL 4.3.3.8, 4.3.3.9; ECSS 8.2.1.2a, b") and the test cases of every verification_plan.md (test and
requirement IDs), and writes docs/compliance.md: for every clause of the matrix the requirements that trace to it and
the test cases that verify them.

A clause whose owner module has no testbench yet is planned. A clause with test cases of tested modules is verified
when its owner, every module also involved (column "Also involved") and every module with a requirement that traces
to it have a testbench, and partly verified otherwise, planned for the phase of the modules without a testbench (the
earliest phase of the clauses they own). A test case of a plan may be planned for a later phase, marked in its ID
cell: "`test_x` (TC-CORE-15, phase b)". It covers its requirements but needs no testbench yet and does not count as
run: a clause with a requirement that only planned test cases cover is partly verified, planned for that phase. A
clause of a phase later than the phase in development (PHASE) counts its owner modules as without a testbench: it is
planned for its phase, or partly verified when run test cases trace to it, and never verified. With --check the file is not written; the exit code is 1 when docs/compliance.md differs from the generated text, when a
clause owned by a tested module has no test case, when a requirement of a tested module has no test case, when a
test case of a plan is not run by a testbench, or when a test case marked for a later phase is already run by one.
"""

import re
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "compliance.md"

# Building block prefix of the architecture -> module
MODULES = {"CD": "o1553_codec", "RT": "o1553_rt", "HI": "o1553_host", "BC": "o1553_bc", "BM": "o1553_bm",
           "DB": "o1553_dbt"}
# Phase in development: a clause of a later phase counts its owner modules as without a testbench (o1553_dbt implements
# DB-1 in phase d and DB-2 in phase e)
PHASE = "d"
STANDARDS = {"MIL": "MIL-STD-1553B", "ECSS": "ECSS-E-ST-50-13C"}
SECTIONS = {"MIL": "### 10.1 ", "ECSS": "### 10.2 "}
REQ_ID_RE = re.compile(r"^[A-Z0-9]+(-[A-Z0-9]+)*-\d{2}$")
CLAUSE = r"\d+(?:\.\d+)+"


def table_rows(text):
    """Rows of markdown tables as lists of cells (header and separator rows included)."""
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("|") and line.endswith("|"):
            yield [c.strip() for c in line.strip("|").split("|")]


def letter_range(first, last):
    return {chr(c) for c in range(ord(first), ord(last) + 1)}


def parse_clauses(cell, standard=None):
    """Clause references of a cell as a list of (standard, clause, letters or None). A part may start with a standard
    ("MIL ", "ECSS ", "[MIL] "); a part without one continues the previous standard. Forms: '4.3.3.8',
    '4.3.3.5.1.7.1 to 4.3.3.5.1.7.17', '8.2.1.1a to e', '8.6.2.2e', 'f to m', 'f' (letters of the last clause)."""
    refs = []
    cell = re.sub(r"\([^)]*\)", "", cell.replace("\\[", "").replace("\\]", "").replace("[", "").replace("]", ""))
    last = None
    for part in re.split(r"[,;]", cell):
        part = part.strip()
        m = re.match(r"^(MIL|ECSS)\s+(.*)$", part)
        if m:
            standard, part = m.group(1), m.group(2).strip()
        if standard is None or not part:
            continue
        m = re.match(rf"^({CLAUSE})\s+to\s+({CLAUSE})$", part)
        if m:
            first, end = m.group(1).split("."), m.group(2).split(".")
            if len(first) == len(end) and first[:-1] == end[:-1] and int(first[-1]) <= int(end[-1]):
                for n in range(int(first[-1]), int(end[-1]) + 1):
                    refs.append((standard, ".".join(first[:-1] + [str(n)]), None))
            else:
                refs += [(standard, m.group(1), None), (standard, m.group(2), None)]
            last = refs[-1]
            continue
        m = re.match(rf"^({CLAUSE})([a-z])\d*\s+to\s+([a-z])$", part)
        if m:
            last = (standard, m.group(1), letter_range(m.group(2), m.group(3)))
            refs.append(last)
            continue
        m = re.match(rf"^({CLAUSE})([a-z])?\d*(?:\.\d+)?$", part)
        if m:
            last = (standard, m.group(1), {m.group(2)} if m.group(2) else None)
            refs.append(last)
            continue
        m = re.match(r"^([a-z])\d*(?:\s+to\s+([a-z]))?$", part)
        if m and last and last[0] == standard:
            letters = letter_range(m.group(1), m.group(2)) if m.group(2) else {m.group(1)}
            last = (standard, last[1], letters)
            refs.append(last)
    return refs


def covers(row_ref, req_ref):
    """A clause of the matrix covers a requirement reference of the same standard to the same clause (and letter)
    or to one of its sub-clauses."""
    (rs, rc, rl), (qs, qc, ql) = row_ref, req_ref
    if rs != qs:
        return False
    if qc == rc:
        return rl is None or ql is None or bool(rl & ql)
    return qc.startswith(rc + ".")


def expand_ids(cell):
    """Requirement IDs of a test row: 'CD-EN-01, CD-DE-01 to 04, RT-MC-01, 02' -> full list."""
    ids = []
    last = None
    for part in [p.strip() for p in cell.split(",")]:
        m = re.match(r"^([A-Z0-9]+(?:-[A-Z0-9]+)*-)(\d+)(?:\s+to\s+(?:[A-Z0-9]+(?:-[A-Z0-9]+)*-)?(\d+))?", part)
        if m:
            prefix, first = m.group(1), int(m.group(2))
            end = int(m.group(3)) if m.group(3) else first
            width = len(m.group(2))
            ids += [f"{prefix}{n:0{width}d}" for n in range(first, end + 1)]
            last = (prefix, width)
            continue
        m = re.match(r"^(\d+)(?:\s+to\s+(\d+))?$", part)
        if m and last:
            prefix, width = last
            first = int(m.group(1))
            end = int(m.group(2)) if m.group(2) else first
            ids += [f"{prefix}{n:0{width}d}" for n in range(first, end + 1)]
    return ids


def load_requirements():
    """Requirements of the module specifications: ID -> (module, clause references)."""
    reqs = {}
    for spec in sorted(ROOT.glob("hdl/*/docs/specification.md")):
        module = spec.parent.parent.name
        for row in table_rows(spec.read_text(encoding="utf-8")):
            if len(row) >= 3 and REQ_ID_RE.match(row[0]):
                reqs[row[0]] = (module, parse_clauses(row[-1]))
    return reqs


def load_tests():
    """Test cases of the verification plans: test ID -> requirement IDs, the test cases planned for a later phase
    (test ID -> phase), the test names of the plans of tested modules that no testbench of the repository runs (a
    module without a testbench is in specification), and the planned test names that a testbench already runs."""
    tests = {}
    owners = {}
    planned = {}
    names = set()
    planned_names = set()
    tested = tested_modules()
    for plan in sorted(ROOT.glob("hdl/*/docs/verification_plan.md")):
        module = plan.parent.parent.name
        for row in table_rows(plan.read_text(encoding="utf-8")):
            m = re.search(r"\((TC-[A-Z0-9]+-\d+)(?:,\s*phase\s+([a-z]))?\)", row[0]) if row else None
            if len(row) >= 3 and row[0].startswith("`test_"):
                tid = m.group(1) if m else row[0]
                tests.setdefault(tid, set()).update(expand_ids(row[-1]))
                owners[tid] = module
                name = row[0].split("`")[1]
                if m and m.group(2):
                    # A test case of a later phase: its testbench comes with that phase
                    planned[tid] = m.group(2)
                    planned_names.add(name)
                elif module in tested:
                    names.add(name)
            elif len(row) >= 3 and row[0].startswith("`lint/synth_check.py`"):
                # Elaboration and synthesis checks run by the CI with lint/synth_check.py
                if m and m.group(2):
                    tests.setdefault(m.group(1), set()).update(expand_ids(row[-1]))
                    owners[m.group(1)] = module
                    planned[m.group(1)] = m.group(2)
                    continue
                tests.setdefault("synth_check", set()).update(expand_ids(row[-1]))
                owners.setdefault("synth_check", module)
                if module in tested and not (ROOT / "lint" / "synth_check.py").exists():
                    names.add("lint/synth_check.py")
    run_names = set()
    for tb in ROOT.glob("hdl/*/tb/*.vhd"):
        run_names.update(re.findall(r'run\("(test_\w+)"\)', tb.read_text(encoding="utf-8")))
    return tests, owners, planned, sorted(names - run_names), sorted(planned_names & run_names)


def tested_modules():
    return {tb.parent.parent.name for tb in ROOT.glob("hdl/*/tb/*_tb.vhd")}


def load_matrix():
    """Rows of the tables 10.1 and 10.2: (standard, clause cell, title, owner, also involved, phase, level)."""
    text = (ROOT / "docs" / "architecture.md").read_text(encoding="utf-8")
    section = text[text.index("## 10 Requirement traceability matrix"):text.index("## 11 ")]
    rows = []
    for std, head in SECTIONS.items():
        start = section.index(head)
        nxt = [section.index(h, start + 1) for h in SECTIONS.values() if section.find(h, start + 1) > 0]
        part = section[start:min(nxt) if nxt else len(section)]
        for row in table_rows(part):
            if len(row) >= 6 and re.match(rf"^{CLAUSE}", row[0]):
                rows.append((std, row[0], row[1], row[2], row[3], row[4], row[5]))
    return rows


def owner_modules(owner):
    return sorted({MODULES[p] for p in re.findall(r"\b([A-Z]{2})-\d+", owner) if p in MODULES})


def test_key(tid):
    parts = tid.split("-")
    if len(parts) < 2:
        return ("~", 0)
    return (parts[1], int(parts[2]) if len(parts) > 2 and parts[2].isdigit() else 0)


def main():
    reqs = load_requirements()
    tests, owners, planned, not_run, planned_run = load_tests()
    tested = tested_modules()
    # Requirements with a test case that a testbench runs; the others of the plans have planned test cases only
    covered_run = set().union(*(ids for t, ids in tests.items() if t not in planned))
    covered = set().union(*tests.values()) if tests else set()
    matrix = load_matrix()
    # Phase of a module: the earliest phase of the clauses it owns
    module_phase = {}
    for _, _, _, owner, _, phase, _ in matrix:
        for module in owner_modules(owner):
            if phase:
                module_phase[module] = min(module_phase.get(module, phase), phase)
    lines = [
        "# Open1553: Compliance Matrix",
        "",
        "Generated by `python tools/compliance.py` from the requirement traceability matrix of the",
        "[architecture](architecture.md) (section 10), the requirements of the module specifications and the test cases",
        "of the module verification plans. `python tools/compliance.py --check` fails when a clause or a requirement",
        "of a tested module has no test case, or when a test case of a plan is not run by a testbench.",
        "",
        "A clause is listed with every requirement whose reference lies in the clause, and with the test cases that",
        "verify these requirements. A clause whose owner module has no testbench yet is planned for the phase of the",
        "architecture. A clause with test cases is verified when its owner, every module also involved and every module",
        "with a requirement that traces to it have a testbench, and partly verified while one of them has none; the",
        "phase is then that of the modules without a testbench. A test case that its plan marks for a later phase",
        "counts as planned: a clause with a requirement that only such test cases cover is partly verified, planned for",
        f"that phase. Phase {PHASE} is in development: a clause of a later phase counts its owner modules as without a",
        "testbench, so it is planned for its phase, or partly verified when test cases of an earlier phase trace to it; it",
        "is never verified. The interpretations of the standards are listed in section 6 of the architecture.",
    ]
    missing = []
    counts = {}
    for n, (std, title) in enumerate(STANDARDS.items(), start=1):
        lines += [
            "",
            f"## {n}. {title}",
            "",
            "| Clause | Title | Owner | Requirements | Test cases | Status |",
            "| --- | --- | --- | --- | --- | --- |",
        ]
        for rstd, clause, name, owner, contrib, phase, level in (r for r in matrix if r[0] == std):
            refs = parse_clauses(clause, rstd)
            req_ids = sorted(r for r, (_, rr) in reqs.items() if any(covers(a, b) for a in refs for b in rr))
            test_ids = sorted({t for t, ids in tests.items() if ids & set(req_ids)}, key=lambda t: (test_key(t), t))
            run_ids = [t for t in test_ids if owners.get(t) in tested and t not in planned]
            modules = owner_modules(owner)
            # A clause of a later phase than the one in development: its owner modules count as without a testbench
            later_row = bool(phase) and phase > PHASE
            row_tested = tested - set(modules) if later_row else tested
            # Modules that the clause involves: owner, column "Also involved", and the modules of its requirements
            involved = set(owner_modules(f"{owner} {contrib}")) | {reqs[r][0] for r in req_ids}
            # Requirements of the clause whose test cases are all planned for a later phase
            later_reqs = [r for r in req_ids if r in covered and r not in covered_run and reqs[r][0] in tested]
            later_tests = {planned[t] for t in test_ids if t in planned and tests[t] & set(later_reqs)}
            if owner.startswith(("Out of scope", "Not a requirement")):
                status = "Out of scope"
            elif owner.startswith("User guide"):
                status = "User guide"
            elif run_ids and level == "Target" and not later_row:
                status = "Interface verified; target hardware"
            elif run_ids and (involved - row_tested or later_reqs):
                # The requirements of tested modules are verified; a module the clause involves has no testbench yet,
                # or a requirement has only test cases of a later phase: planned for that phase
                later = sorted(({phase if later_row and m in modules else module_phase.get(m, phase)
                                 for m in involved - row_tested} | later_tests) - {""})
                status = (f"Partly verified; planned (phase{'s' if len(later) > 1 else ''} {', '.join(later)})"
                          if later else "Partly verified; planned")
            elif run_ids:
                status = "Verified"
            elif later_tests:
                status = f"Planned (phase{'s' if len(later_tests) > 1 else ''} {', '.join(sorted(later_tests))})"
            elif modules and not set(modules) & row_tested:
                status = f"Planned (phase {phase})" if phase else "Planned"
            else:
                status = "Not traced"
                missing.append(f"{std} {clause}")
            key = status.split(" (")[0].replace("; planned", "")
            counts[key] = counts.get(key, 0) + 1
            lines.append(f"| {clause} | {name} | {owner} | {', '.join(req_ids) or '-'} | "
                         f"{', '.join(test_ids) or '-'} | {status} |")
    summary = "Clauses: " + "; ".join(f"{k.lower()} {v}" for k, v in sorted(counts.items())) + "."
    lines += [""] + textwrap.wrap(summary, width=120, break_on_hyphens=False) + [
        "",
        f"## {len(STANDARDS) + 1}. Requirements",
        "",
        "Requirements of the module specifications and the test cases that verify them.",
        "",
        "| Module | Requirements | Verified by a test case | Planned test cases only | Without a test case |",
        "| --- | --- | --- | --- | --- |",
    ]
    untested = sorted(r for r, (m, _) in reqs.items() if r not in covered and m in tested)
    later_only = sorted(r for r, (m, _) in reqs.items() if r in covered and r not in covered_run and m in tested)
    for module in sorted({m for m, _ in reqs.values()}):
        ids = [r for r, (m, _) in reqs.items() if m == module]
        gaps = [r for r in ids if r not in covered]
        later = [r for r in ids if r in covered and r not in covered_run]
        if module in tested:
            lines.append(f"| `{module}` | {len(ids)} | {len(ids) - len(gaps) - len(later)} | "
                         f"{', '.join(later) or '-'} | {', '.join(gaps) or '-'} |")
        else:
            lines.append(f"| `{module}` | {len(ids)} | {len(ids) - len(gaps)} | - | in specification |")
    totals = (f"Requirements: {len(reqs)}; of tested modules without a test case: {len(untested)}, with planned test "
              f"cases only: {len(later_only)}; test cases of the plans not run by a testbench: {len(not_run)}.")
    lines += [""] + textwrap.wrap(totals, width=120, break_on_hyphens=False) + [""]
    stale = False
    if "--check" not in sys.argv:
        OUT.write_text("\n".join(lines), encoding="utf-8", newline="\n")
        print(f"written {OUT.relative_to(ROOT).as_posix()}")
    else:
        current = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
        if current != "\n".join(lines):
            print(f"{OUT.relative_to(ROOT).as_posix()} is out of date, run without --check")
            stale = True
    for c in missing:
        print(f"clause not traced: {c}")
    for r in untested:
        print(f"requirement without a test case: {r}")
    for t in not_run:
        print(f"test case not run by a testbench: {t}")
    for t in planned_run:
        print(f"test case run by a testbench but marked for a later phase: {t}")
    return 1 if stale or missing or untested or not_run or planned_run else 0


if __name__ == "__main__":
    sys.exit(main())
