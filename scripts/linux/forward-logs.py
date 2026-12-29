#!/usr/bin/env python3
"""Forward selected lab Kubernetes/CRI metadata to Syslog; persist file offsets."""
import glob
import json
import os
import re
import syslog
import time
from pathlib import Path

STATE = Path('/var/lib/soccloud-logs/cursors.json')
SOURCES = {
    'web': ('/var/log/containers/soc-web-*_soc-lab_web-*.log', syslog.LOG_LOCAL0),
    'db': ('/var/log/containers/postgres-*_soc-lab_postgres-*.log', syslog.LOG_LOCAL2),
    'k3s': ('/var/lib/rancher/k3s/server/logs/audit.log', syslog.LOG_LOCAL1),
}


def clean_text(value, max_length=180):
    return str(value if value is not None else '')[:max_length].replace('\r',' ').replace('\n',' ')


def normalize(source, line):
    if source in ('web','db'):
        parts = line.rstrip('\n').split(' ', 3)
        if len(parts) != 4 or parts[2] != 'F':
            return None  # do not forward partial CRI records
        created, _, _, msg = parts
        if source == 'db':
            # Do not forward statements, credentials, or arbitrary DB log text.
            # Keep connection/error event types only, with original timestamp.
            for pattern, kind in [(r'password authentication failed','db_auth_failure'),(r'connection authorized','db_connection'),(r'disconnection:','db_disconnection'),(r'FATAL:','db_fatal')]:
                if re.search(pattern,msg,re.I):
                    return {'event_source':'postgres','event':kind,'cri_time':created}
            return None
        try:
            value = json.loads(msg)
        except json.JSONDecodeError:
            return None
        if not isinstance(value,dict) or value.get('event') not in ('login','startup','database_error','http_not_found'):
            return None
        # Allowlist fields, never pass request bodies or arbitrary data.
        return {'event_source':'soc-web','cri_time':created,**{k:clean_text(value[k]) for k in ('event','username','source_ip','outcome','status','operation','epoch','port') if k in value}}
    try:
        value = json.loads(line)
    except json.JSONDecodeError:
        return None
    if not isinstance(value,dict):
        return None
    obj = value.get('objectRef') or {}
    subresource = obj.get('subresource') or ''
    if value.get('stage') != 'ResponseComplete' and not (value.get('stage') == 'ResponseStarted' and subresource == 'exec'):
        return None
    user = value.get('user') or {}
    code = (value.get('responseStatus') or {}).get('code',0)
    try:
        code = int(code)
    except (ValueError,TypeError):
        code = 0
    verb = value.get('verb','')
    if verb not in ('create','update','patch','delete','deletecollection') and code < 400 and obj.get('resource') != 'secrets' and subresource != 'exec':
        return None
    return {'event_source':'k3s-audit','event':'api_request','audit_id':clean_text(value.get('auditID')),'stage_time':clean_text(value.get('stageTimestamp')),'verb':clean_text(verb),'user':clean_text(user.get('username')),'resource':clean_text(obj.get('resource')),'subresource':clean_text(subresource),'namespace':clean_text(obj.get('namespace')),'name':clean_text(obj.get('name')),'status':code}


def save_cursors(cursors):
    STATE.parent.mkdir(parents=True,exist_ok=True)
    tmp = STATE.with_suffix('.tmp')
    tmp.write_text(json.dumps(cursors),encoding='utf-8')
    os.chmod(tmp,0o600)
    tmp.replace(STATE)


def main():
    try:
        cursors=json.loads(STATE.read_text(encoding='utf-8'))
    except (OSError,ValueError):
        cursors={}
    syslog.openlog('soccloud-forwarder',syslog.LOG_PID)
    while True:
        seen=set()
        for source,(pattern,facility) in SOURCES.items():
            for path in glob.glob(pattern):
                try:
                    with open(path,'rb') as f:
                        stat=os.fstat(f.fileno())
                        key=f'{source}:{stat.st_dev}:{stat.st_ino}'
                        seen.add(key)
                        pos=cursors.get(key,0)
                        f.seek(pos if pos<=stat.st_size else 0)
                        for _ in range(500):
                            line=f.readline(262144)
                            if not line: break
                            if not line.endswith(b'\n'):
                                # wait for completion, discard oversized record safely
                                if len(line)>=262144: cursors[key]=f.tell()
                                break
                            record=normalize(source,line.decode('utf-8',errors='replace'))
                            if record is not None:
                                syslog.syslog(facility|syslog.LOG_INFO,json.dumps(record,separators=(',',':'),ensure_ascii=True))
                            cursors[key]=f.tell()
                except OSError:
                    continue
        # Keep cursors only for active files, bounding state size during pod rotations.
        cursors={key:pos for key,pos in cursors.items() if key in seen}
        save_cursors(cursors)
        time.sleep(5)


if __name__=='__main__': main()
