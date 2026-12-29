#!/usr/bin/env python3
"""Check that every name exported by a public module is documented, and the reverse.

A public module is the one in <directory>/library.dylan that has the same name as its library. The
names it creates must be the same as those with a directive or in the first column of a table in
doc/source/<library>.rst. Names that it exports from another library may be documented there too.
"""

import pathlib
import re
import sys

TOP = pathlib.Path(__file__).resolve().parent.parent
LIBRARIES = {
    "http-shared": "shared",
    "http-server": "server",
    "http-client": "client",
    "http2": "http2",
    "toml": "toml",
}
DIRECTIVE = re.compile(
    r"^\.\. (?:class|constant|function|generic-function|macro|method|type|variable):: (\S+)", re.M)
TABLE_ROW = re.compile(r"^ +\* - ``(\S+)``$", re.M)


def module_names(path, module):
    """Return the names created by a module definition, and those it exports from others."""
    text = re.sub(r"//.*", "", path.read_text())
    match = re.search(rf"^define module {re.escape(module)}\n(.*?)^end", text, re.M | re.S)
    if not match:
        sys.exit(f"{path}: module {module} not found")
    definition = match.group(1)
    created = re.findall(r"^\s*create\s+(.*?);", definition, re.M | re.S)
    reexported = re.findall(r"import:\s*{(.*?)},\s*export: all", definition, re.S)
    return split_names(created), split_names(reexported)


def split_names(clauses):
    return {name.strip().lstrip("\\") for clause in clauses for name in clause.split(",")}


def main():
    failed = False
    for library, directory in LIBRARIES.items():
        source = TOP / directory / "library.dylan"
        page = TOP / "doc" / "source" / f"{library}.rst"
        created, reexported = module_names(source, library)
        text = page.read_text()
        documented = set(DIRECTIVE.findall(text))
        in_tables = set(TABLE_ROW.findall(text))
        for name in sorted(created - documented - in_tables):
            print(f"{page.relative_to(TOP)}: {name} is exported but not documented")
            failed = True
        for name in sorted(documented - created - reexported):
            print(f"{page.relative_to(TOP)}: {name} is documented but not exported")
            failed = True
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
