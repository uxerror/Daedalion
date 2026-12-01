"""Require each declared gdUnit case in the selected reports, including parameter rows."""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


def verify(reports):
    expected = {}
    for path in Path("tests").rglob("*.gd"):
        names = set(re.findall(r"^func (test_\w+)\(", path.read_text(), re.M))
        if names:
            expected[str(path)] = names
    cases = {}
    for report in reports:
        for suite in ET.parse(report).getroot().findall("testsuite"):
            path = f"{suite.get('package')}/{suite.get('name')}.gd"
            names = [row.attrib["name"] for row in suite.findall("testcase")]
            if (path in cases or len(names) != int(suite.attrib["tests"])
                    or len(set(names)) != len(names)
                    or any(int(suite.get(key, 0)) for key in ("errors", "failures", "flaky", "skipped"))
                    or {name.split(":")[0] for name in names} != expected.get(path)):
                raise ValueError(f"{path}: incomplete or failing suite in {report}")
            cases[path] = names
    if cases.keys() != expected.keys():
        raise ValueError(f"missing suites: {sorted(expected.keys() - cases.keys())}")
    print(f"Verified {sum(map(len, cases.values()))} cases, {len(cases)} suites, "
          f"{sum(map(len, expected.values()))} test declarations")
    return cases


if __name__ == "__main__":
    verify(sys.argv[1:])
