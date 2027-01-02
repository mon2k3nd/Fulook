import sqlite3,json
from pathlib import Path
p=Path(__file__).resolve().parents[1]/'contracts'
db=sqlite3.connect(':memory:')
db.executescript((p/'journal.sql').read_text())
db.execute("INSERT INTO session VALUES('a','receive','b','checking',1,0,0)")
for rev,state in enumerate(['verified','existing','pending','excluded','failed','writing','verified']):
 db.execute("INSERT INTO item VALUES(?,?,?,?,?,?,?,?,?,?,?)",('a',int(rev>0),str(rev),'photo','src','dst',9,state,'proof','test',0))
assert db.execute("SELECT * FROM totals").fetchone()==('a',6,1,1,1,1,2)
for command in ["UPDATE item SET verified_ref=NULL WHERE state='verified'","UPDATE item SET reason=NULL WHERE state='failed'","UPDATE item SET expected_bytes=-1"]:
 try:db.execute(command)
 except sqlite3.IntegrityError:continue
 raise AssertionError(command)
db.execute("DELETE FROM session")
assert db.execute('SELECT count(*) FROM item').fetchone()==(0,)
d=json.loads((p/'screens.json').read_text())
assert all(a.split('>')[-1] in [*d,'BACK'] for v in d.values() for a in v[5:])
print('OK • revision, report counts, verification evidence, failure reason, size, cleanup, references')
