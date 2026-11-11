#!/usr/bin/env python3
"""Limited host contracts; NOT Dart parsing, type-checking, Flutter tests or API acceptance."""
from pathlib import Path
import re, sqlite3, json, hashlib, os, tempfile
root=Path(__file__).resolve().parents[1]

def structure(s):
    pairs={'(':')','[':']','{':'}'}
    def string(i, raw=False):
        quote=s[i]; marker=quote*3 if s[i:i+3]==quote*3 else quote
        i+=len(marker)
        while i<len(s):
            if s.startswith(marker,i): return i+len(marker)
            if not raw and s[i]=='\\': i+=2;continue
            if not raw and s.startswith('${',i): i=code(i+2,'}');continue
            i+=1
        raise ValueError('unterminated string')
    def code(i, stop=None):
        while i<len(s):
            c=s[i]
            if c==stop: return i+1
            if s.startswith('//',i):
                j=s.find('\n',i);i=len(s) if j<0 else j+1;continue
            if s.startswith('/*',i):
                depth=1;i+=2
                while i<len(s) and depth:
                    if s.startswith('/*',i):depth+=1;i+=2
                    elif s.startswith('*/',i):depth-=1;i+=2
                    else:i+=1
                if depth:raise ValueError('unterminated comment')
                continue
            if c=='r' and i+1<len(s) and s[i+1] in "'\"": i=string(i+1,True);continue
            if c in "'\"":i=string(i);continue
            if c in pairs:i=code(i+1,pairs[c]);continue
            if c in ')]}':raise ValueError(f'unexpected {c} line {s.count(chr(10),0,i)+1}')
            i+=1
        if stop:raise ValueError(f'missing {stop}')
        return i
    code(0)

results=[]
paths = [*(root/'apps/comicnotes/lib/features/companions').glob('*.dart'),
    *(root/'apps/comicnotes/test').glob('companion*.dart'),
    root/'packages/comicnotes_database/lib/src/database_schema.dart',
    root/'apps/comicnotes/lib/app/app_dependencies.dart',
    root/'apps/comicnotes/lib/features/editorial/editorial_dialog.dart']
for p in sorted(paths):
    text=p.read_text(); structure(text)
    assert all(not line.endswith((' ','\t')) for line in text.splitlines()),p
    results.append(str(p.relative_to(root)))
print('Dart delimiter/string structure checked (NOT parser/type checker):',len(results))

schema=(root/'packages/comicnotes_database/lib/src/database_schema.dart').read_text()
ddl=re.findall(r"database\.execute\(\s*'''(CREATE.*?)'''\s*,?\s*\);",schema,re.S)
assert len(ddl)==4,len(ddl)
def db31():
    db=sqlite3.connect(':memory:',isolation_level=None)
    db.execute('PRAGMA foreign_keys=ON')
    db.execute('CREATE TABLE documents(id TEXT PRIMARY KEY,format TEXT,fingerprint TEXT,page_count INT)')
    db.execute("INSERT INTO documents VALUES('book','cbz',?,2)",['a'*64])
    db.execute('PRAGMA user_version=31')
    return db

db=db31();before=db.execute('SELECT * FROM documents').fetchall()
db.execute('BEGIN IMMEDIATE')
for sql in ddl:db.execute(sql)
db.execute('PRAGMA user_version=32');db.execute('COMMIT')
assert db.execute('PRAGMA user_version').fetchone()[0]==32
assert db.execute('SELECT * FROM documents').fetchall()==before
assert db.execute('PRAGMA foreign_key_check').fetchall()==[]
journal=(root/'apps/comicnotes/lib/features/companions/companion_journal.dart').read_text()
insert=re.search(r"database\.execute\(\s*'''(INSERT INTO document_companion_publications.*?)'''",journal,re.S).group(1)
args=['op','book','source','file:1','/books/x.cbz','stamp','a'*64,'b'*64,'{}','x.cbz.manjian.json','c'*64,'[]','{}','2026-11-11T00:00:00Z']
db.execute(insert,args)
assert db.execute('SELECT state FROM document_companion_publications').fetchone()[0]=='prepared'
try: db.execute("UPDATE document_companion_publications SET state='wrong'")
except sqlite3.IntegrityError:pass
else:raise AssertionError('invalid publication state accepted')
db.execute("INSERT INTO document_companion_identities VALUES('book',?,'{}','time')",['a'*64])
db.execute("DELETE FROM documents WHERE id='book'")
assert not db.execute('SELECT * FROM document_companion_publications').fetchall()
assert not db.execute('SELECT * FROM document_companion_identities').fetchall()
db.close()
db=db31();db.execute('CREATE INDEX documents_companion_identity ON documents(id)');db.execute('BEGIN IMMEDIATE')
try:
 for sql in ddl:db.execute(sql)
except sqlite3.OperationalError:db.execute('ROLLBACK')
else:raise AssertionError('injected migration error missing')
assert db.execute('PRAGMA user_version').fetchone()[0]==31
assert db.execute("SELECT name FROM sqlite_master WHERE name='document_companion_publications'").fetchall()==[]
assert db.execute('SELECT * FROM documents').fetchall()==before
db.close()
print('Executed exact Dart SQL text: v31→v32 DDL, journal INSERT, state constraint, FK cleanup, rollback: PASS')

with tempfile.TemporaryDirectory(prefix='companion-link-contract-') as tmp:
 p=Path(tmp);(p/'stage').write_bytes(b'snapshot');os.link(p/'stage',p/'final')
 try:os.link(p/'stage',p/'final')
 except FileExistsError:pass
 else:raise AssertionError('link replaced existing file')
 (p/'stage').unlink();assert (p/'final').read_bytes()==b'snapshot'
print('Host POSIX no-replace hardlink behavior (not Dart FFI invocation): PASS')
print(json.dumps({'dart_files_structurally_checked':results,'actual_dart_test_execution':False,'actual_flutter_execution':False},ensure_ascii=False,indent=2))
