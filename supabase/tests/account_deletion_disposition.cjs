const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
const { createAccountDeletionService } = require('../../functions/account-deletion');

async function openDatabase(container, requireEmpty = true) {
  if (!container) return new PGlite({ extensions: { pgcrypto } });
  // Connect through Podman to an isolated local database. Never accept a
  // remote database URL or a container with external network access.
  const { execFileSync, spawn } = require('node:child_process');
  const { Duplex } = require('node:stream');
  const { Client } = require('pg');
  assert.match(container, /^turfscore-deletion-rehearsal-[0-9]+$/);
  assert.equal(execFileSync('podman', ['inspect', container, '--format', '{{.HostConfig.NetworkMode}}'], {encoding:'utf8'}).trim(), 'none');
  const client = new Client({
    user: 'postgres', database: 'turfscore_rehearsal', host: '127.0.0.1', port: 5432, ssl: false,
    stream: () => {
      const child = spawn('podman', ['exec','-i',container,'nc','127.0.0.1','5432'], {stdio:['pipe','pipe','ignore']});
      const stream = Duplex.from({ readable: child.stdout, writable: child.stdin });
      stream.connect = () => { queueMicrotask(() => stream.emit('connect')); return stream; };
      stream.setNoDelay = () => stream;
      stream.setKeepAlive = () => stream;
      child.on('error', error => stream.destroy(error));
      return stream;
    },
  });
  await client.connect();
  const result = await client.query("select count(*)::int as count from public.profiles");
  if (requireEmpty) assert.equal(result.rows[0].count, 0, 'Use a fresh schema-only rehearsal database');
  return { query: (sql, args) => client.query(sql, args), exec: sql => client.query(sql), close: () => client.end() };
}

async function run() {
  const container = process.argv[2];
  const db = await openDatabase(container);
  const uuid = n => '10000000-0000-0000-0000-' + String(n).padStart(12, '0');
  try {
    if (!container) {
    await db.exec('create role anon; create role authenticated; create role service_role bypassrls');
    for (const migration of [
      '20260825_milestone7_hardened_rls_and_identity_bridge.sql',
      '20261129_participant_completed_match_history.sql',
      '20261205220000_remove_legacy_public_cloud_policies.sql',
      '20261126_live_innings_opening_players.sql',
      '20261127020000_second_innings_opening_players.sql',
      '20261127010000_manual_match_end_sync.sql',
      '20261130120000_reconcile_historical_players.sql',
      '20261206010000_account_deletion_match_disposition.sql',
      '20261206011000_account_deletion_jobs.sql',
      '20261206012000_account_deletion_identity_fence.sql',
      '20261206013000_account_deletion_finalize.sql',
      '20261206014000_account_deletion_request.sql',
      '20261206015000_account_deletion_archives.sql',
      '20261206016000_account_deletion_worker_lease.sql',
      '20261130121000_guest_player_profile_setup.sql',
      '20261204120000_reconcile_guest_players_by_verified_phone.sql',
      '20261206017000_account_deletion_cleanup.sql',
      '20261206018000_require_verified_historical_links.sql',
      '20261206019000_purge_expired_deletion_markers.sql',
      '20261206020000_anonymize_retained_player.sql',
      '20261206021000_archive_owned_shared_scorecard.sql',
      '20261123_push_notification_system.sql',
      '20261206022000_account_deletion_owned_matches.sql',
      '20261206023000_retain_historical_player_names.sql',
      '20261206024000_participant_live_scorecard_read.sql',
      '20261208100000_player_privacy_modes.sql',
      '20261218120000_delete_firebase_only_identity.sql',
      '20261218121000_align_canonical_player_uniqueness.sql',
      '20261219100000_retry_verified_deleted_identity.sql',
    ]) await db.exec(readFileSync('supabase/migrations/' + migration, 'utf8'));
    }
    await db.exec(readFileSync('docs/play-readiness/deletion-preflight.sql', 'utf8'));
    const owner = uuid(1), member = uuid(2);
    for (const [profile, uid, phone] of [[owner,'scorer','+15550000001'],[member,'member','+15550000002']]) {
      await db.query('insert into profiles(id,firebase_uid,phone_normalized,display_name) values ($1,$2,$3,$4)', [profile,uid,phone,uid === 'member' ? 'Arjun K' : 'Synthetic Scorer']);
    }
    for (const [player,claim] of [[10,owner],[11,member],[12,null],[13,null]]) {
      await db.query('insert into players(id,display_name,phone_normalized,claimed_by_profile_id) values ($1,$2,$3,$4)',
        [uuid(player),player === 11 ? 'Arjun K' : player === 12 ? 'Arjun' : 'Synthetic',player === 10 ? '+15550000001' : '+15550000002',claim]);
    }
    await db.query('insert into historical_player_links values ($1,$2,$3)', [uuid(12),uuid(11),'+15550000002']);
    for (const n of [20,21,22]) await db.query('insert into teams(id,name,short_name) values ($1,$2,$2)',[uuid(n),'XI']);
    const cases = [
      [30,'completed',11,true,20,'archive'], [31,'completed',12,true,21,'archive'],
      [32,'completed',13,true,21,'delete'], [33,'completed',10,true,20,'delete'],
      [34,'live',11,true,20,'delete'], [35,'draft',11,true,20,'delete'],
      [36,'completed',11,false,20,'delete'], [37,'completed',11,true,22,'delete'],
      [38,'completed',11,true,20,'other owner'],
    ];
    for (const [n,status,player,playing,team] of cases) {
      await db.query('insert into matches(id,status,team1_id,team2_id,created_by_profile_id) values ($1,$2,$3,$4,$5)',
        [uuid(n),status,uuid(20),uuid(21),n === 38 ? member : owner]);
      await db.query('insert into match_players(match_id,player_id,is_playing_xi,team_id) values ($1,$2,$3,$4)',
        [uuid(n),uuid(player),playing,uuid(team)]);
    }
    await db.query("select set_config('request.jwt.claims', $1, false)",
      [JSON.stringify({ sub: 'member', phone_number: '+15550000002' })]);
    await db.exec('set role authenticated');
    // Include an unlinked player in a scorecard the caller legitimately sees.
    await db.exec('reset role');
    await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
      [uuid(30),uuid(13),uuid(21)]);
    await db.exec('set role authenticated');
    const { rows: [shared] } = await db.query(
      'select get_participant_scorecard_directory_rpc($1::uuid[]) as directory',
      [[uuid(30),uuid(31),uuid(32)]],
    );
    const unlinked = shared.directory.players.find(player => player.id === uuid(13));
    assert.ok(unlinked);
    assert.equal(unlinked.phone_normalized, undefined);
    assert.equal(shared.directory.players.find(player => player.id === uuid(12)).phone_normalized,
      '+15550000002');
    assert.deepEqual((await db.query('select id from matches where id=$1', [uuid(32)])).rows, []);
    const { rows: [identity] } = await db.query('select claim_player_identity_rpc() as result');
    assert.deepEqual(identity.result.historical_player_ids, [uuid(12)]);
    assert.deepEqual((await db.query('select get_guest_player_profile_setup_rpc() as setup')).rows,
      [{ setup: null }]);
    await db.exec('reset role');
    assert.deepEqual((await db.query('select historical_player_id from historical_player_links')).rows,
      [{ historical_player_id: uuid(12) }]);
    const sql = "select * from turfscore_deletion.owned_match_dispositions($1) order by match_id";
    const expected = cases.filter(row => row[5] !== 'other owner');
    const {rows} = await db.query(sql,[owner]);
    assert.deepEqual(rows.map(r => [r.match_id,r.disposition]),
      expected.map(([n,,,,,action]) => [uuid(n),action]));
    await db.query('insert into turfscore_deletion.archived_matches(match_id) values ($1)', [uuid(30)]);
    await assert.rejects(db.query("update matches set status='live' where id=$1", [uuid(30)]), { code:'55000' });
    await assert.rejects(db.query('delete from match_players where match_id=$1', [uuid(30)]), { code:'55000' });
    await assert.rejects(db.query('insert into innings(id,match_id,innings_number) values ($2,$1,1)', [uuid(30),uuid(42)]), { code:'55000' });
    await db.query('insert into innings(id,match_id,innings_number) values ($2,$1,1)', [uuid(31),uuid(43)]);

    const archive = 'select turfscore_deletion.archive_owned_shared_scorecard($1,$2) as archived';
    assert.equal((await db.query(archive, [uuid(32),owner])).rows[0].archived, false);
    await db.query("update matches set end_note='Private note' where id=$1", [uuid(38)]);
    assert.equal((await db.query(archive, [uuid(38),owner])).rows[0].archived, false);
    await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
      [uuid(38),uuid(10),uuid(21)]);
    await db.query('insert into innings(id,match_id,innings_number) values ($1,$2,1)',
      [uuid(40),uuid(38)]);
    await db.query(`
      insert into deliveries(id,match_id,innings_id,over_number,ball_number,sequence_in_over,runs_batter,scorer_device_id)
      values ($1,$2,$3,0,1,1,4,'private-device')
    `, [uuid(41),uuid(38),uuid(40)]);
    assert.equal((await db.query(archive, [uuid(38),member])).rows[0].archived, true);
    assert.deepEqual((await db.query(
      'select created_by_profile_id, end_note, status from matches where id=$1', [uuid(38)],
    )).rows, [{created_by_profile_id:null,end_note:null,status:'completed'}]);
    await db.query("select set_config('request.jwt.claims', $1, false)",
      [JSON.stringify({ sub: 'scorer', phone_number: '+15550000001' })]);
    await db.exec('set role authenticated');
    assert.deepEqual((await db.query(
      'select id, runs_batter, scorer_device_id from deliveries where match_id=$1',
      [uuid(38)],
    )).rows, [{id:uuid(41),runs_batter:4,scorer_device_id:null}]);
    await db.exec('reset role');
    await assert.rejects(db.query('delete from deliveries where id=$1', [uuid(41)]), { code:'55000' });
    await db.query("insert into profiles(firebase_uid,phone_normalized) values ('synthetic-user','+15550000009')");
    await db.query(`
      insert into players(id,display_name,phone_normalized,claimed_by_profile_id)
      select $1,'Synthetic','+15550000009',id from profiles where firebase_uid = 'synthetic-user'
    `, [uuid(14)]);
    const request = 'select request_account_deletion_job($1) as id';
    await db.exec('set role service_role');
    const { rows: [job] } = await db.query(request, ['synthetic-user']);
    assert.equal((await db.query(request, ['synthetic-user'])).rows[0].id, job.id);
    const lease = 'select * from lease_account_deletion_job()';
    assert.deepEqual((await db.query(lease)).rows, [
      { id: job.id, firebase_uid: 'synthetic-user', stage: 'requested' },
    ]);
    assert.deepEqual((await db.query(lease)).rows, []);

    await assert.rejects(db.query(request, ['']), { code: '22023' });
    await db.exec('reset role');
    await assert.rejects(
      db.query("insert into turfscore_deletion.jobs(firebase_uid) values ('synthetic-user')"),
      { code: '23505' },
    );
    await assert.rejects(
      db.query("update turfscore_deletion.jobs set stage = 'completed' where id = $1", [job.id]),
      { code: '23514' },
    );
    await db.query("select set_config('request.jwt.claims', $1, false)",
      [JSON.stringify({ sub: 'synthetic-user' })]);
    assert.equal((await db.query('select current_firebase_uid() as uid')).rows[0].uid, null);
    await assert.rejects(db.query("insert into profiles(firebase_uid,phone_normalized) values ('synthetic-user','+15550000009')"), { code: '42501' });
    await db.query("update turfscore_deletion.jobs set next_attempt_at = now() - interval '1 second' where id = $1", [job.id]);
    await db.exec('set role service_role');
    assert.equal((await db.query(lease)).rows[0].id, job.id);
    await db.exec('reset role');
    const clean = 'select clean_account_deletion_job($1) as cleaned';
    const finish = 'select public.finish_account_deletion_job($1) as finished';
    const purge = 'select purge_expired_account_deletion_markers() as removed';
    await assert.rejects(db.query(finish, [job.id]), { code: '55000' });
    await db.query("update turfscore_deletion.jobs set next_attempt_at = now() - interval '1 second' where id = $1", [job.id]);
    await db.exec('set role service_role');
    const { rows: [scorerJob] } = await db.query(request, ['scorer']);
    await assert.rejects(db.query(clean, [scorerJob.id]), { code: '55000' });
    await db.exec('reset role');
    await db.query('delete from turfscore_deletion.jobs where id = $1', [scorerJob.id]);
    await db.exec('set role service_role');
    const deletionEvents = [];
    const worker = createAccountDeletionService({
      auth: {
        verifyIdToken: async (token, checkRevoked) => {
          assert.equal(token, 'fresh-phone-token');
          assert.equal(checkRevoked, true);
          return {
            auth_time: Math.floor(Date.now() / 1000),
            uid: 'synthetic-user',
            phone_number: '+15550000009',
            firebase: { sign_in_provider: 'phone' },
          };
        },
        revokeRefreshTokens: async uid => {
          assert.equal(uid, 'synthetic-user');
          deletionEvents.push('firebase_tokens_revoked');
        },
        deleteUser: async uid => {
          assert.equal(uid, 'synthetic-user');
          deletionEvents.push('firebase_user_deleted');
        },
      },
      rpc: async (name, args) => {
        if (name === 'request_account_deletion_job') {
          const result = await db.query(request, [args.p_verified_uid]);
          return result.rows[0].id;
        }
        if (name === 'lease_account_deletion_job') return (await db.query(lease)).rows;
        if (name === 'clean_account_deletion_job') {
          deletionEvents.push('supabase_personal_data_removed');
          return (await db.query(clean, [args.p_job_id])).rows[0].cleaned;
        }
        if (name === 'finish_account_deletion_job') {
          const result = (await db.query(finish, [args.p_job_id])).rows[0].finished;
          deletionEvents.push('deletion_finalized');
          return result;
        }
        if (name === 'purge_expired_account_deletion_markers') {
          return (await db.query(purge)).rows[0].removed;
        }
        assert.fail(`Unexpected deletion RPC: ${name}`);
      },
    });
    assert.equal(await worker.request('Bearer fresh-phone-token'), job.id,
      'Freshly authenticated request is idempotent for the existing account job');
    assert.equal(await worker.purgeExpiredMarkers(), 0);
    assert.equal(await worker.runNext(), true);
    assert.equal(await worker.runNext(), false);
    assert.deepEqual(deletionEvents, [
      'supabase_personal_data_removed', 'firebase_tokens_revoked',
      'firebase_user_deleted', 'deletion_finalized',
    ]);
    await db.exec('reset role');
    assert.deepEqual((await db.query('select id from players where id = $1', [uuid(14)])).rows, []);
    assert.deepEqual((await db.query("select id from profiles where firebase_uid = 'synthetic-user'")).rows, []);
    const { rows: [completedJob] } = await db.query(
      'select stage, firebase_uid from turfscore_deletion.jobs where id = $1', [job.id],
    );
    assert.deepEqual(completedJob, { stage: 'completed', firebase_uid: null });
    assert.equal((await db.query(
      'select count(*)::int as count from turfscore_deletion.revoked_identities where expires_at > now()',
    )).rows[0].count, 1, 'Only the short-lived identity suppression digest remains');
    assert.equal((await db.query('select current_firebase_uid() as uid')).rows[0].uid, null);
    await db.query("select set_config('request.jwt.claims', $1, false)",
      [JSON.stringify({ sub: 'new-firebase-identity', phone_number: '+15550000009' })]);
    assert.equal((await db.query('select current_firebase_uid() as uid')).rows[0].uid, 'new-firebase-identity');
    await db.exec('set role authenticated');
    const { rows: [newProfile] } = await db.query(
      "select complete_player_profile_setup_rpc('New Synthetic Account','allRounder','rightHand','rightArmSpin') as result",
    );
    assert.equal(newProfile.result.firebase_uid, 'new-firebase-identity');
    await db.exec('reset role');
    assert.deepEqual((await db.query(
      'select display_name,phone_normalized from players where claimed_by_profile_id=$1',
      [newProfile.result.profile_id],
    )).rows, [{ display_name: 'New Synthetic Account', phone_normalized: '+15550000009' }]);
    assert.deepEqual((await db.query('select get_guest_player_profile_setup_rpc() as setup')).rows,
      [{ setup: null }], 'A new identity must not relink deleted historical player records by phone');
    await db.query(`
      insert into turfscore_deletion.revoked_identities
      values (sha256(convert_to('expired-user', 'UTF8')), now() - interval '1 second')
    `);
    await db.exec('set role service_role');
    assert.equal((await db.query(purge)).rows[0].removed, 1);
    assert.equal((await db.query(purge)).rows[0].removed, 0);
    await db.exec('reset role');
    assert.equal((await db.query('select count(*)::int as count from turfscore_deletion.revoked_identities')).rows[0].count, 1);
    const anonymize = 'select turfscore_deletion.anonymize_retained_player($1,$2) as changed';
    assert.equal((await db.query(anonymize, [uuid(11),owner])).rows[0].changed, false);
    assert.equal((await db.query(anonymize, [uuid(11),member])).rows[0].changed, true);
    const { rows: [retained] } = await db.query(
      'select display_name,phone_normalized,claimed_by_profile_id from players where id=$1', [uuid(11)],
    );
    assert.deepEqual(retained, {
      display_name: 'Arjun K', phone_normalized: null, claimed_by_profile_id: null,
    });
    assert.deepEqual((await db.query(
      'select player_id from match_players where match_id=$1 and player_id=$2', [uuid(30),uuid(11)],
    )).rows, [{player_id:uuid(11)}]);
    const { rows: [alias] } = await db.query(
      'select display_name,phone_normalized from players where id=$1', [uuid(12)],
    );
    assert.deepEqual(alias, { display_name: 'Arjun', phone_normalized: null });
    assert.deepEqual((await db.query('select * from historical_player_links')).rows, []);
    assert.deepEqual((await db.query(
      'select player_id from match_players where match_id=$1 and player_id=$2', [uuid(31),uuid(12)],
    )).rows, [{player_id:uuid(12)}]);
    assert.equal((await db.query(
      'select phone_normalized from players where id=$1', [uuid(13)],
    )).rows[0].phone_normalized, '+15550000002');
    await db.query("insert into profiles(id,firebase_uid,phone_normalized) values ($1,'scorecard-viewer','+15550000026')", [uuid(27)]);
    await db.query("insert into players(id,display_name,phone_normalized,claimed_by_profile_id) values ($1,'Scorecard Viewer','+15550000026',$2)", [uuid(26),uuid(27)]);
    await db.query("insert into profiles(id,firebase_uid,phone_normalized,display_name) values ($1,'participant-delete','+15550000029','Saravana 2')", [uuid(29)]);
    await db.query("insert into players(id,display_name,phone_normalized,claimed_by_profile_id) values ($1,'Saravana 2','+15550000029',$2)", [uuid(28),uuid(29)]);
    await db.query("insert into matches(id,status,team1_id,team2_id,created_by_profile_id) values ($1,'completed',$2,$3,$4)",
      [uuid(39),uuid(20),uuid(21),owner]);
    await db.query('insert into match_players(match_id,player_id,team_id,is_playing_xi) values ($1,$2,$3,true)',
      [uuid(39),uuid(28),uuid(20)]);
    await db.query('insert into match_players(match_id,player_id,team_id,is_playing_xi) values ($1,$2,$3,true)',
      [uuid(39),uuid(26),uuid(21)]);
    await db.query("insert into notifications(recipient_profile_id,notification_type,title,body,data) values ($1,'system_alert','Saravana 2 update','Saravana 2 has joined','{}')", [member]);
    await db.exec('set role service_role');
    const { rows: [participantJob] } = await db.query(request, ['participant-delete']);
    assert.equal((await db.query(clean, [participantJob.id])).rows[0].cleaned, true);
    await db.exec('reset role');
    assert.deepEqual((await db.query('select display_name,phone_normalized from players where id=$1',[uuid(28)])).rows,
      [{display_name:'Saravana 2',phone_normalized:null}]);
    assert.deepEqual((await db.query('select player_id from match_players where match_id=$1 order by player_id',[uuid(39)])).rows,
      [{player_id:uuid(26)},{player_id:uuid(28)}]);
    await db.query("select set_config('request.jwt.claims', $1, false)",
      [JSON.stringify({ sub: 'scorecard-viewer', phone_number: '+15550000026' })]);
    await db.exec('set role authenticated');
    const { rows: [retainedDirectory] } = await db.query(
      'select get_participant_scorecard_directory_rpc($1::uuid[]) as directory', [[uuid(39)]],
    );
    assert.equal(retainedDirectory.directory.players.find(player => player.id === uuid(28)).display_name,
      'Saravana 2');
    assert.equal(retainedDirectory.directory.players.find(player => player.id === uuid(28)).phone_normalized,
      undefined);
    assert.deepEqual((await db.query('select id from players where id=$1',[uuid(28)])).rows, []);
    await db.exec('reset role');
    assert.equal((await db.query('select title from notifications where recipient_profile_id=$1',[member])).rows[0].title,'TurfScore update');
    // A separate scorer fixture owns teams and matches.
    await db.query("insert into profiles(id,firebase_uid,phone_normalized) values ($1,'archive-owner','+15550000019')", [uuid(19)]);
    await db.query("insert into teams(id,name,short_name,owner_profile_id,city,logo_url) values ($1,'Personal XI','PX',$2,'Private city','private-logo')", [uuid(24),uuid(19)]);
    await db.query("insert into matches(id,status,team1_id,team2_id,created_by_profile_id) values ($1,'completed',$2,$3,$4)",
      [uuid(50),uuid(24),uuid(21),uuid(19)]);
    await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
      [uuid(50),uuid(10),uuid(21)]);
    for (const n of [51]) {
      await db.query("insert into matches(id,status,team1_id,team2_id,created_by_profile_id) values ($1,'completed',$2,$3,$4)",
        [uuid(n),uuid(20),uuid(21),uuid(19)]);
    }

    await db.exec('set role service_role');
    const { rows: [archiveJob] } = await db.query(request, ['archive-owner']);
    assert.equal((await db.query(clean, [archiveJob.id])).rows[0].cleaned, true);
    await db.exec('reset role');
    assert.deepEqual((await db.query(
      'select id,created_by_profile_id from matches where id=$1', [uuid(50)],
    )).rows, [{id:uuid(50),created_by_profile_id:null}]);
    assert.deepEqual((await db.query(
      'select name,owner_profile_id,city,logo_url from teams where id=$1', [uuid(24)],
    )).rows, [{name:'Archived team',owner_profile_id:null,city:null,logo_url:null}]);
    // A Firebase-only identity can be removed without touching unrelated guest rows.
    await db.exec('set role service_role');
    const { rows: [firebaseOnly] } = await db.query(request, ['verified-firebase-only']);
    assert.equal((await db.query(request, ['verified-firebase-only'])).rows[0].id, firebaseOnly.id);
    await db.exec('reset role');
    await assert.rejects(db.query("insert into profiles(firebase_uid,phone_normalized) values ('verified-firebase-only','+15550000088')"), { code: '42501' });
    await db.query("select set_config('request.jwt.claims', $1, false)", [JSON.stringify({sub:'verified-firebase-only',phone_number:'+15550000088'})]);
    await db.exec('set role authenticated');
    await assert.rejects(db.query("select bootstrap_user_profile_rpc('Stale account')"), {code:'42501'});
    await assert.rejects(db.query("select sync_user_identity_rpc('+15550000088','Stale account')"), {code:'42501'});
    await db.exec('reset role');
    const unrelated = await db.query('select id, phone_normalized from players order by id');
    await db.exec('set role service_role');
    assert.equal((await db.query(clean, [firebaseOnly.id])).rows[0].cleaned, true);
    assert.equal((await db.query(clean, [firebaseOnly.id])).rows[0].cleaned, true);
    // Synthetic test substitutes successful Firebase deletion before finalization.
    assert.equal((await db.query(finish, [firebaseOnly.id])).rows[0].finished, true);
    await db.exec('reset role');
    assert.deepEqual((await db.query('select id, phone_normalized from players order by id')).rows, unrelated.rows);
    assert.deepEqual((await db.query('select stage, firebase_uid from turfscore_deletion.jobs where id=$1',[firebaseOnly.id])).rows,
      [{stage:'completed',firebase_uid:null}]);
    await assert.rejects(db.query("insert into profiles(firebase_uid,phone_normalized) values ('verified-firebase-only','+15550000088')"), { code: '42501' });
    await db.exec('set role authenticated');
    await assert.rejects(db.query("select bootstrap_user_profile_rpc('Stale account')"), {code:'42501'});
    await assert.rejects(db.query("select sync_user_identity_rpc('+15550000088','Stale account')"), {code:'42501'});
    await db.exec('reset role');

    // A fresh verified Firebase-only request during the suppression window
    // gets a new cleanup job, but the UID remains fenced against provisioning.
    await db.exec('set role service_role');
    const { rows: [retryOnly] } = await db.query(request,['verified-firebase-only']);
    assert.notEqual(retryOnly.id,firebaseOnly.id);
    assert.equal((await db.query(request,['verified-firebase-only'])).rows[0].id,retryOnly.id);
    assert.equal((await db.query(clean,[retryOnly.id])).rows[0].cleaned,true);
    assert.equal((await db.query(finish,[retryOnly.id])).rows[0].finished,true);
    await db.exec('reset role');
    assert.equal((await db.query("select current_firebase_uid() as uid")).rows[0].uid,null);
    assert.deepEqual((await db.query('select id, phone_normalized from players order by id')).rows, unrelated.rows);
    await assert.rejects(db.query("insert into profiles(firebase_uid,phone_normalized) values ('verified-firebase-only','+15550000088')"), {code:'42501'});

    // Scorecard references must survive production's ON DELETE RESTRICT FKs.
    const restrictedUid = 'restricted-fk-player';
    await db.query("insert into profiles(id,firebase_uid,phone_normalized,display_name) values ($1,$2,'+15550000089','Historical Player')", [uuid(60),restrictedUid]);
    await db.query("insert into players(id,display_name,phone_normalized,claimed_by_profile_id) values ($1,'Historical Player','+15550000089',$2)", [uuid(61),uuid(60)]);
    await assert.rejects(db.query("insert into players(id,display_name,claimed_by_profile_id) values ($1,'Duplicate canonical',$2)", [uuid(62),uuid(60)]), {code:'23505'});
    await db.query("insert into matches(id,status,team1_id,team2_id,created_by_profile_id,team_a_captain_id,team_a_wicketkeeper_id) values ($1,'completed',$2,$3,$4,$5,$5)", [uuid(63),uuid(20),uuid(21),owner,uuid(61)]);
    await db.query('insert into match_players(match_id,player_id,team_id,is_playing_xi) values ($1,$2,$3,true),($1,$4,$5,true)',[uuid(63),uuid(61),uuid(20),uuid(26),uuid(21)]);
    await db.query('insert into innings(id,match_id,innings_number,opening_striker_id,opening_bowler_id) values ($1,$2,1,$3,$3)',[uuid(64),uuid(63),uuid(61)]);
    await db.query('insert into deliveries(id,match_id,innings_id,over_number,ball_number,sequence_in_over,runs_batter,striker_id,non_striker_id,bowler_id,dismissed_player_id,fielder_id) values ($1,$2,$3,0,1,1,4,$4,$4,$4,$4,$4)',[uuid(65),uuid(63),uuid(64),uuid(61)]);
    const scorecardBefore = (await db.query('select id,match_id,innings_id,runs_batter,striker_id,non_striker_id,bowler_id,dismissed_player_id,fielder_id from deliveries where id=$1',[uuid(65)])).rows;
    await db.exec('set role service_role');
    const { rows: [restrictedJob] } = await db.query(request,[restrictedUid]);
    assert.equal((await db.query(clean,[restrictedJob.id])).rows[0].cleaned,true);
    assert.equal((await db.query(finish,[restrictedJob.id])).rows[0].finished,true);
    await db.exec('reset role');
    assert.deepEqual((await db.query('select id,match_id,innings_id,runs_batter,striker_id,non_striker_id,bowler_id,dismissed_player_id,fielder_id from deliveries where id=$1',[uuid(65)])).rows,scorecardBefore);
    assert.deepEqual((await db.query('select display_name,phone_normalized,claimed_by_profile_id from players where id=$1',[uuid(61)])).rows,[{display_name:'Historical Player',phone_normalized:null,claimed_by_profile_id:null}]);

    if (container) {
      // Use two real PostgreSQL connections to verify the UID lock closes the
      // gap between queuing account deletion and creating a missing profile.
      const other = await openDatabase(container, false);
      try {
        await db.exec('begin');
        const { rows: [raceJob] } = await db.query(request,['race-request-first']);
        await other.exec("set lock_timeout = '5s'");
        const otherPid = (await other.query('select pg_backend_pid() as pid')).rows[0].pid;
        const insertion = other.query("insert into profiles(firebase_uid,phone_normalized) values ('race-request-first','+15550000090')").then(
          () => ({succeeded:true}), error => ({code:error.code}));
        let waiting = false;
        for (let i=0; i<30; i++) {
          const result = await db.query("select exists(select 1 from pg_locks where pid=$1 and locktype='advisory' and not granted) as waiting",[otherPid]);
          if (result.rows[0].waiting) { waiting=true; break; }
          await new Promise(resolve => setTimeout(resolve, 50));
        }
        assert.equal(waiting,true,'Profile write must wait on the deletion request UID lock');
        await db.exec('commit');
        assert.deepEqual(await insertion,{code:'42501'});
        assert.equal((await db.query(clean,[raceJob.id])).rows[0].cleaned,true);
        assert.equal((await db.query(finish,[raceJob.id])).rows[0].finished,true);

        // Reverse order: previously started profile setup commits first;
        // deletion must observe the profile and clean it normally.
        await db.exec('begin');
        await db.query("insert into profiles(firebase_uid,phone_normalized) values ('race-profile-first','+15550000091')");
        const requesting = other.query(request,['race-profile-first']);
        waiting = false;
        for (let i=0; i<30; i++) {
          const result = await db.query("select exists(select 1 from pg_locks where pid=$1 and locktype='advisory' and not granted) as waiting",[otherPid]);
          if (result.rows[0].waiting) { waiting=true; break; }
          await new Promise(resolve => setTimeout(resolve, 50));
        }
        assert.equal(waiting,true,'Deletion request must wait for profile provisioning');
        await db.exec('commit');
        const raceProfileJob = (await requesting).rows[0];
        assert.equal((await db.query(clean,[raceProfileJob.id])).rows[0].cleaned,true);
        assert.equal((await db.query(finish,[raceProfileJob.id])).rows[0].finished,true);
        assert.equal((await db.query("select count(*)::int as count from profiles where firebase_uid='race-profile-first'")).rows[0].count,0);
      } finally {
        await db.exec('rollback');
        await other.close();
      }
    }
    for (const role of ['anon','authenticated']) {
      await db.exec('set role ' + role);
      await assert.rejects(db.query(sql,[owner]), { code:'42501' });
      await assert.rejects(db.query(finish, [job.id]), { code: '42501' });
      await assert.rejects(db.query(request, ['synthetic-user']), { code: '42501' });
      await assert.rejects(db.query(lease), { code: '42501' });
      await assert.rejects(db.query(purge), { code: '42501' });
      await assert.rejects(db.query(clean, [job.id]), { code: '42501' });
      await assert.rejects(db.query('select * from turfscore_deletion.jobs'), { code: '42501' });
      await db.exec('reset role');
    }
    console.log('Passed match disposition, deletion job constraints and caller isolation checks');
  } finally {
    await db.close();
  }
}
run().catch(error => { console.error(error.stack); process.exitCode = 1; });
