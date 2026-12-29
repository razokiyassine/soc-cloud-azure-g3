#!/usr/bin/env bash
# Exercise only disposable lab objects via the VM's existing managed identity.
set -euo pipefail
account=${1:?Provide the lab storage account name as a positional parameter.}
mode=${2:-full}
[[ $mode == full || $mode == baseline ]] || exit 1
[[ $account =~ ^stsoccloudg3[a-z0-9]{8}$ ]] || { echo 'Unexpected lab account name.' >&2; exit 1; }
role=$(hostname -s)
[[ $role == soc-app || $role == soc-test ]] || { echo 'Run on a SOC lab VM only.' >&2; exit 1; }
python3 - "$account" "$role" "$mode" <<'PY'
import datetime,email.utils,json,sys,urllib.error,urllib.parse,urllib.request,uuid

account,role,mode=sys.argv[1:]
client=urllib.request.build_opener(urllib.request.ProxyHandler({}))
imds='http://169.254.169.254/metadata/identity/oauth2/token?'+urllib.parse.urlencode({'api-version':'2018-02-01','resource':'https://storage.azure.com/'})
with client.open(urllib.request.Request(imds,headers={'Metadata':'true'}),timeout=10) as res:
    token=json.loads(res.read())['access_token']
print('Managed identity token obtained (not displayed).')
base=f'https://{account}.blob.core.windows.net'

def request(method,path,data=None,auth=True,extra=None):
    headers={'x-ms-version':'2023-11-03','x-ms-date':email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc),usegmt=True)}
    if auth: headers['Authorization']='Bearer '+token
    if extra: headers.update(extra)
    req=urllib.request.Request(base+path,data=data,headers=headers,method=method)
    try:
        with client.open(req,timeout=15) as res: return res.status,res.read(),res.headers.get('ETag')
    except urllib.error.HTTPError as exc:
        print(f'{method} {path.split("?")[0]}: {exc.code} ({exc.headers.get("x-ms-error-code","n/a")})')
        return exc.code,b'',None

def assert_status(label,status,expected):
    print(f'{label}: HTTP {status}, expected {expected} — '+('PASS' if status==expected else 'FAIL'))
    if status!=expected: raise SystemExit(1)

listing='?restype=container&comp=list&maxresults=1'
if role=='soc-test':
    code,_,_=request('GET','/lab-data'+listing)
    assert_status('TEST identity (no Blob grant)',code,403)
    raise SystemExit(0)
code,_,_=request('GET','/lab-data'+listing)
assert_status('APP identity lab-data list',code,200)
if mode=='baseline':
    print('Baseline: permitted Blob list only; no denied access or deletion.')
    raise SystemExit(0)
code,_,_=request('GET','/lab-reports'+listing)
assert_status('APP identity lab-reports denied (scope boundary)',code,403)
blob='/lab-data/identity-test-'+uuid.uuid4().hex+'.txt'
payload=b'SOC lab disposable identity test\n'
code,_,etag=request('PUT',blob,payload,extra={'x-ms-blob-type':'BlockBlob','If-None-Match':'*','Content-Type':'text/plain'})
assert_status('APP blob write',code,201)
try:
    code,body,_=request('GET',blob)
    assert_status('APP blob read',code,200)
    if body!=payload: raise SystemExit('Blob integrity failed.')
    print('Blob content integrity: PASS')
    code,_,_=request('GET',blob,auth=False)
    if code not in (401,403,404,409): raise SystemExit('Unexpected anonymous access result: '+str(code))
    print(f'Anonymous blob read denied: HTTP {code} — PASS')
finally:
    headers={'If-Match':etag} if etag else {}
    code,_,_=request('DELETE',blob,extra=headers)
    assert_status('APP cleanup of its disposable test blob',code,202)
PY
