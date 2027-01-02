PRAGMA foreign_keys = ON;
CREATE TABLE session(
 id TEXT PRIMARY KEY NOT NULL, role TEXT NOT NULL CHECK(role IN ('send','receive')),
 peer_ref TEXT NOT NULL, phase TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=0),
 last_event INTEGER NOT NULL DEFAULT 0, updated_ms INTEGER NOT NULL
);
CREATE TABLE item(
 sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL, id TEXT NOT NULL,
 kind TEXT NOT NULL, source_ref TEXT NOT NULL, target_ref TEXT, expected_bytes INTEGER CHECK(expected_bytes>=0),
 state TEXT NOT NULL CHECK(state IN ('pending','staging','staged','writing','checking','verified','existing','failed','excluded')),
 verified_ref TEXT, reason TEXT, retries INTEGER NOT NULL DEFAULT 0 CHECK(retries>=0),
 PRIMARY KEY(sid,revision,id),
 CHECK(state NOT IN ('verified','existing') OR (verified_ref IS NOT NULL AND target_ref IS NOT NULL)),
 CHECK(state NOT IN ('failed','excluded') OR reason IS NOT NULL)
);
CREATE TABLE chunk(
 sid TEXT NOT NULL, revision INTEGER NOT NULL, item_id TEXT NOT NULL, idx INTEGER NOT NULL CHECK(idx>=0),
 offset_bytes INTEGER NOT NULL CHECK(offset_bytes>=0), length_bytes INTEGER NOT NULL CHECK(length_bytes>0),
 digest BLOB NOT NULL, durable INTEGER NOT NULL CHECK(durable IN(0,1)),
 PRIMARY KEY(sid,revision,item_id,idx),
 FOREIGN KEY(sid,revision,item_id) REFERENCES item(sid,revision,id) ON DELETE CASCADE
);
CREATE TABLE followup(
 sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL,
 id TEXT NOT NULL, reason TEXT NOT NULL, guide_key TEXT NOT NULL,
 origin TEXT NOT NULL CHECK(origin IN ('system','user','provider')),
 user_marked_ms INTEGER, evidence_ref TEXT, PRIMARY KEY(sid,revision,id)
);
CREATE VIEW totals AS SELECT s.id,COUNT(i.id) AS listed,
 COUNT(CASE WHEN i.state='verified' THEN 1 END) AS saved,
 COUNT(CASE WHEN i.state='existing' THEN 1 END) AS existing_count,
 COUNT(CASE WHEN i.state='failed' THEN 1 END) AS failed,
 COUNT(CASE WHEN i.state='excluded' THEN 1 END) AS excluded,
 COUNT(CASE WHEN i.state IN ('pending','staging','staged','writing','checking') THEN 1 END) AS pending
 FROM session s LEFT JOIN item i ON s.id=i.sid AND i.revision=s.revision GROUP BY s.id;
