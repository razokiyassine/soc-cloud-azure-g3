#!/usr/bin/env bash
# Run only on existing SOC lab VMs, after approved ABAC deployment.
set -Eeuo pipefail
account=${1:?Provide existing lab storage account name.}
run_id=${2:?Provide unique test run ID (16 lowercase hex characters).}
[[ $account =~ ^stsoccloudg3[a-z0-9]{8}$ && $run_id =~ ^[a-f0-9]{16}$ ]] || { echo 'Unexpected lab account or run ID.' >&2; exit 1; }
host=$(hostname -s)
[[ $host == soc-app || $host == soc-test ]] || { echo 'Lab VM only.' >&2; exit 1; }
python3 - "$account" "$run_id" "$host" <<'PY'
import datetime
import email.utils
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

account, run_id, host = sys.argv[1:]

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
imds = 'http://169.254.169.254/metadata/identity/oauth2/token?' + urllib.parse.urlencode({
    'api-version': '2018-02-01', 'resource': 'https://storage.azure.com/'})
with client.open(urllib.request.Request(imds, headers={'Metadata': 'true'}), timeout=10) as res:
    token = json.loads(res.read())['access_token']
print(f'{host} | ABAC test run: {run_id} | managed identity obtained (token not displayed)')
base = f'https://{account}.blob.core.windows.net'
container = '/lab-abac-v2'
allowed_name = f'allowed/proof-{run_id}.txt'
restricted_name = f'restricted/proof-{run_id}.txt'
allowed = f'{container}/{allowed_name}'
restricted = f'{container}/{restricted_name}'
payload = f'SOC Cloud G3 V2 | fictitious ABAC demonstration | {run_id}\n'.encode()
put_headers = {'x-ms-blob-type': 'BlockBlob', 'If-None-Match': '*', 'Content-Type': 'text/plain'}

def request(method, path, data=None, extra=None):
    headers = {'x-ms-version': '2023-11-03',
               'x-ms-date': email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc), usegmt=True),
               'Authorization': 'Bearer ' + token}
    if extra:
        headers.update(extra)
    req = urllib.request.Request(base + path, data=data, headers=headers, method=method)
    try:
        with client.open(req, timeout=20) as res:
            return res.status, res.read(), ''
    except urllib.error.HTTPError as exc:
        return exc.code, b'', exc.headers.get('x-ms-error-code', 'unknown')

def check(label, result, expected, data=None, permission_denial=False):
    status, body, code = result
    ok = status == expected and (data is None or data == body)
    if permission_denial:
        # Do not count a network firewall or unrecognized denial as an ABAC proof.
        ok = ok and code == 'AuthorizationPermissionMismatch'
    print(f'{label}: HTTP {status} (expected {expected})'
          + (f' [{code}]' if code else '') + (' - PASS' if ok else ' - FAIL'))
    if not ok:
        raise SystemExit(1)

list_query = '?restype=container&comp=list&maxresults=1'
if host == 'soc-app':
    # Seed only disposable, uniquely named objects, refusing overwrite.
    for path in (allowed, restricted):
        result = request('PUT', path, payload, put_headers)
        if result[0] == 412:
            print(f'{path}: already exists; checking exact content before reusing.')
        else:
            check(f'APP creates {path}', result, 201)
        check(f'APP reads {path}', request('GET', path), 200, data=payload)
    check('V1 APP lab-data list remains permitted', request('GET', '/lab-data' + list_query), 200)
    check('V1 APP lab-reports still denied', request('GET', '/lab-reports' + list_query), 403, permission_denial=True)
    print('APP_ABAC_FIXTURES=PASS | two verified fictitious documents; retained for proof.')
else:
    # The same identity, network, container and token: only the path changes.
    check('TEST reads allowed document', request('GET', allowed), 200, data=payload)
    check('TEST reads restricted document', request('GET', restricted), 403, permission_denial=True)
    prefix_list = container + list_query + '&' + urllib.parse.urlencode({'prefix': allowed_name})
    result = request('GET', prefix_list)
    check('TEST lists with allowed prefix', result, 200)
    names = [n.text for n in ET.fromstring(result[1]).findall('.//Blob/Name')]
    if allowed_name not in names or any(not n or not n.startswith('allowed/') for n in names):
        raise SystemExit('Allowed prefix listing content: FAIL')
    print('Allowed prefix listing content: PASS')
    check('TEST unfiltered listing denied', request('GET', container + list_query), 403, permission_denial=True)
    check('TEST restricted prefix listing denied', request('GET', container + list_query + '&prefix=restricted%2F'), 403, permission_denial=True)
    # Attempt to create only an extra disposable marker, never overwrite the fixtures.
    probe = f'{container}/allowed/write-probe-{run_id}.txt'
    result = request('PUT', probe, payload, put_headers)
    if result[0] == 201:
        print(f'Unexpected write allowed; disposable marker created at {probe}. Review permissions; do not proceed.')
    check('TEST write denied by Reader role', result, 403, permission_denial=True)
    check('V1 TEST lab-data still denied', request('GET', '/lab-data' + list_query), 403, permission_denial=True)
    check('V1 TEST lab-reports still denied', request('GET', '/lab-reports' + list_query), 403, permission_denial=True)
    print('TEST_ABAC_VALIDATION=PASS | positive, negative, prefix and RBAC regression tests.')
PY
