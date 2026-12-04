"""Require each declared gdUnit case in the selected reports, including parameter rows."""
import argparse
import os
from pathlib import Path
import re
import xml.etree.ElementTree as ET


def declarations(manifest=None):
    if manifest is None:
        paths = sorted(Path("tests").rglob("*.gd"))
    else:
        paths = [Path(p) for p in Path(manifest).read_text().splitlines() if p]
    expected = {}
    for path in paths:
        names = set(re.findall(r"^func (test_\w+)\(", path.read_text(), re.M))
        if names:
            expected[str(path)] = names
        elif manifest is not None:
            raise ValueError(f"{path}: selected suite has zero declarations")
    if not expected:
        raise ValueError("empty expected gdUnit manifest")
    return expected


def verify(reports, manifest=None):
    expected = declarations(manifest)
    cases = {}
    unmeasured = 0
    for report in reports:
        for suite in ET.parse(report).getroot().findall("testsuite"):
            path = f"{suite.get('package')}/{suite.get('name')}.gd"
            names = [row.attrib["name"] for row in suite.findall("testcase")]
            skipped = [row for row in suite.findall("testcase") if row.find("skipped") is not None]
            allowed = (os.getenv("GAME_REQUIRE_ENET") != "1" and path == "tests/net/enet_transport_test.gd"
                       and len(skipped) == 1
                       and skipped[0].get("name") == "test_throttle_stays_full_under_steady_unreliable_load"
                       and "ENet unmeasured: loopback UDP unavailable" in skipped[0].findtext("skipped", ""))
            if skipped and allowed:
                print(f"SKIPPED {path}: ENet unmeasured (loopback UDP unavailable)")
                unmeasured += 1
            if ((skipped and not allowed) or len(skipped) != int(suite.get("skipped", 0))
                    or path in cases or len(names) != int(suite.attrib["tests"])
                    or len(set(names)) != len(names)
                    or any(int(suite.get(key, 0)) for key in ("errors", "failures", "flaky"))
                    or {name.split(":")[0] for name in names} != expected.get(path)):
                raise ValueError(f"{path}: incomplete or failing suite in {report}")
            cases[path] = names
    if cases.keys() != expected.keys():
        raise ValueError(f"missing suites: {sorted(expected.keys() - cases.keys())}")
    executed = sum(map(len, cases.values())) - unmeasured
    if not executed:
        raise ValueError("zero measured gdUnit cases")
    print(f"Verified {executed} executed cases ({unmeasured} skipped), {len(cases)} suites, "
          f"{sum(map(len, expected.values()))} test declarations")
    return cases


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("reports", nargs="+")
    args = parser.parse_args()
    verify(args.reports, args.manifest)
