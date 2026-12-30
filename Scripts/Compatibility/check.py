#!/usr/bin/env python3
"""One-shot read-only check; no installed application or process is inspected."""
import argparse
import os
import pathlib
import sys
from monitor import Client, CheckError, check, load_reference, write_report

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', help='Explicit official tag; defaults to latest stable release')
    parser.add_argument('--reference', type=pathlib.Path, default=pathlib.Path(__file__).with_name('baseline.json'))
    parser.add_argument('--output', type=pathlib.Path, default=pathlib.Path('build/compatibility'))
    args = parser.parse_args()
    try:
        reference = load_reference(args.reference)
    except CheckError as error:
        # The reference itself is untrusted; do not use its text in the report.
        report = {'schema': 1, 'upstream': 'multica-ai/multica', 'status': 'inconclusive',
                  'production_auto_stop_approved': False,
                  'reference': {'tag': 'unavailable', 'commit': None}, 'candidate': None,
                  'checked_at_utc': 'unavailable', 'error_code': str(error)}
        write_report(args.output, report)
        print('inconclusive: ' + str(error))
        return 3
    report, proposal = check(Client(os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')), reference, args.tag)
    write_report(args.output, report, proposal)
    print('Multica compatibility: ' + report['status'])
    return {'reference-match': 0, 'review-required': 2, 'inconclusive': 3}[report['status']]

if __name__ == '__main__':
    sys.exit(main())
