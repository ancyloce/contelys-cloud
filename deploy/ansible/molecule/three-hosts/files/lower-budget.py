"""Lowers the per-caller count of every shared limit in each instance's rendered routes.

Usage: lower-budget.py <rendered directory> <count>

The bed's V14 spends a budget in a few requests. The edit goes before Edge starts, and is the same in
every instance, so that every instance counts under the one group of the class (Edge's ticket 32).
"""
import pathlib
import sys

import yaml

rendered, count = pathlib.Path(sys.argv[1]), int(sys.argv[2])
for path in sorted(rendered.glob('*/apisix.yaml')):
    document = yaml.safe_load(path.read_text())
    for route in document.get('routes', []):
        limit = (route.get('plugins') or {}).get('limit-count')
        if limit is not None:
            limit['count'] = count
    path.write_text(yaml.safe_dump(document, sort_keys=True) + '#END\n')
