# Production foreign keys

Read-only catalog inspection, 5 December 2026. An omitted deletion action means PostgreSQL uses NO ACTION.

| Child table | Parent table | Constraint |
|---|---|---|
| players | profiles | `FOREIGN KEY (claimed_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| players | profiles | `FOREIGN KEY (created_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| players | profiles | `FOREIGN KEY (claimed_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| players | profiles | `FOREIGN KEY (created_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| teams | profiles | `FOREIGN KEY (owner_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| teams | profiles | `FOREIGN KEY (owner_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| matches | profiles | `FOREIGN KEY (created_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| matches | profiles | `FOREIGN KEY (created_by_profile_id) REFERENCES profiles(id) ON DELETE SET NULL` |
| user_devices | profiles | `FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE` |
| notifications | profiles | `FOREIGN KEY (recipient_profile_id) REFERENCES profiles(id) ON DELETE CASCADE` |
| notification_preferences | profiles | `FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE` |
| teams | players | `FOREIGN KEY (default_captain_id) REFERENCES players(id) ON DELETE SET NULL` |
| team_players | players | `FOREIGN KEY (player_id) REFERENCES players(id) ON DELETE CASCADE` |
| match_players | players | `FOREIGN KEY (player_id) REFERENCES players(id) ON DELETE RESTRICT` |
| deliveries | players | `FOREIGN KEY (bowler_id) REFERENCES players(id) ON DELETE RESTRICT` |
| deliveries | players | `FOREIGN KEY (dismissed_player_id) REFERENCES players(id) ON DELETE SET NULL` |
| deliveries | players | `FOREIGN KEY (fielder_id) REFERENCES players(id) ON DELETE SET NULL` |
| deliveries | players | `FOREIGN KEY (non_striker_id) REFERENCES players(id) ON DELETE RESTRICT` |
| deliveries | players | `FOREIGN KEY (striker_id) REFERENCES players(id) ON DELETE RESTRICT` |
| historical_player_links | players | `FOREIGN KEY (canonical_player_id) REFERENCES players(id)` |
| historical_player_links | players | `FOREIGN KEY (historical_player_id) REFERENCES players(id)` |
| team_players | teams | `FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE CASCADE` |
| matches | teams | `FOREIGN KEY (batting_first_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| matches | teams | `FOREIGN KEY (team1_id) REFERENCES teams(id) ON DELETE RESTRICT` |
| matches | teams | `FOREIGN KEY (team2_id) REFERENCES teams(id) ON DELETE RESTRICT` |
| matches | teams | `FOREIGN KEY (toss_calling_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| matches | teams | `FOREIGN KEY (toss_winner_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| matches | teams | `FOREIGN KEY (winner_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| innings | teams | `FOREIGN KEY (batting_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| innings | teams | `FOREIGN KEY (bowling_team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| match_players | teams | `FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE SET NULL` |
| innings | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| innings | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| match_players | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| match_players | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| deliveries | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| deliveries | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| delivery_tombstones | matches | `FOREIGN KEY (match_id) REFERENCES matches(id) ON DELETE CASCADE` |
| deliveries | innings | `FOREIGN KEY (innings_id) REFERENCES innings(id) ON DELETE CASCADE` |

## Public schema inventory

- **deliveries** — id, match_id, innings_id, over_number, ball_number, striker_id, non_striker_id, bowler_id, runs_batter, extras_type, extras_runs, is_legal, is_boundary_four, is_boundary_six, wicket_type, dismissed_player_id, fielder_id, created_at, event_sequence, sequence_in_over, wide_runs, no_ball_runs, bye_runs, leg_bye_runs, penalty_runs, scorer_device_id, deleted_at
- **delivery_tombstones** — delivery_id, match_id, deleted_at
- **historical_player_links** — historical_player_id, canonical_player_id, verified_phone
- **innings** — id, match_id, innings_number, batting_team_id, bowling_team_id, total_runs, total_wickets, total_balls, status, started_at, completed_at, created_at, updated_at, total_overs, deleted_at, opening_striker_id, opening_non_striker_id, opening_bowler_id
- **match_players** — match_id, player_id, team_id, is_playing, is_captain, created_at, is_playing_xi, is_wicket_keeper, updated_at, deleted_at
- **matches** — id, match_name, team1_id, team2_id, format, total_overs, balls_per_over, venue_name, match_date, status, created_by_profile_id, toss_calling_team_id, toss_winner_team_id, toss_decision, batting_first_team_id, winner_team_id, result_text, created_at, updated_at, tournament_id, max_overs_per_bowler, allow_consecutive_overs, toss_call, coin_result, team_a_captain_id, team_b_captain_id, team_a_wicketkeeper_id, team_b_wicketkeeper_id, loser_team_id, result_type, ended_manually, end_reason_code, end_reason_text, end_note, ended_at, deleted_at
- **notification_preferences** — profile_id, team_notifications, match_notifications, match_reminders, player_activity_notifications, created_at, updated_at
- **notifications** — id, recipient_profile_id, notification_type, title, body, data, reference_id, reference_type, is_read, read_at, idempotency_key, created_at
- **players** — id, display_name, phone_normalized, claimed_by_profile_id, created_by_profile_id, role, batting_style, bowling_style, jersey_number, created_at, updated_at, deleted_at
- **profiles** — id, firebase_uid, phone_normalized, display_name, created_at, updated_at, deleted_at
- **storage bucket count** — 0
- **team_players** — team_id, player_id, role_in_team, is_captain, is_active, created_at, deleted_at
- **teams** — id, name, short_name, logo_url, city, color, default_captain_id, owner_profile_id, created_at, updated_at, deleted_at
- **user_devices** — id, profile_id, fcm_token, platform, device_id, app_version, is_active, created_at, updated_at, last_seen_at
