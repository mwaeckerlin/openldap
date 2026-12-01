# Tests

Register of all tests, sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here.

## E2E (`tests/run.sh` against `tests/docker-compose.yml`)

- **F1** `tests/run.sh` › admin_adds_entries_with_default_schemas, admin_reads_entry — the server of `DOMAIN=example.com` takes the base `dc=example,dc=com` with its entries and returns them.
- **F2** `tests/run.sh` › admin_adds_entries_with_default_schemas, admin_wrong_password_refused — `cn=admin,dc=example,dc=com` writes with `PASSWORD`, a bind with a wrong password is refused.
- **F3** `tests/run.sh` › data_survives_restart — an entry is still there after a container restart.
- **F4** `tests/run.sh` › generated_password_logged_and_valid, generated_password_stored, generated_password_survives_restart, healthcheck_with_stored_password — without `PASSWORD` the logged password binds, equals `/etc/ldap/password`, still binds after a restart, and the health check finds it.
- **F5** `tests/run.sh` › anonymous_reads_nothing, user_reads_other_entries, user_writes_own_entry, user_cannot_write_other_entry — the default rules: anonymous search finds nothing, a user reads other entries, changes his own and is refused with «Insufficient access» on another one.
- **F5** `tests/run.sh` › custom_access_rules_and_schema — `ACCESS_RULES="access to * by * read"` lets an anonymous client read.
- **F6** `tests/run.sh` › indexes_configured, substring_search_over_index — `INDEXES=" index uid eq index cn eq,sub"` with its leading space reaches the configuration as two lines, and a substring search over `cn` answers.
- **F7** `tests/run.sh` › memberof_shows_group, refint_removes_deleted_member — a member of `cn=staff` carries `memberOf`, a deleted member disappears from the group.
- **F8** `tests/run.sh` › admin_adds_entries_with_default_schemas — the default schemas take an entry with `posixAccount` and `sambaSamAccount`.
- **F8** `tests/run.sh` › custom_access_rules_and_schema, schema_not_listed_is_not_loaded — `SCHEMAS` with `openssh-lpk` takes an `ldapPublicKey` entry and, without `samba`, refuses a `sambaSamAccount` entry.
- **F9** `tests/run.sh` › database_written_by_uid_102, ldap_user_uid_102 — the database file belongs to uid 102, and `/etc/passwd` of the image gives the user `ldap` uid 102.
- **F10** `tests/run.sh` › startup_backup_written, backup_name_carries_date_and_time — after a restart `/var/backups` holds `<YYYYMMDDHHMM>-startup-data.ldif` with the entries (regression: the old name carried the month where the minute belongs).
- **F10, F11** `tests/run.sh` › startup_backup_in_same_minute_keeps_earlier_archive, restore_in_same_minute_keeps_earlier_archive — an archive planted under the name of the current and of the next minute is unchanged after a start and after a restore, and one new archive exists (regression: both operations overwrote an archive of the same minute).
- **F11** `tests/run.sh` › restore_from_backup, restored_file_moved_to_backups — the startup backup of one server, put into `/var/restore` of a fresh one, gives the same entries, and the file moves to `/var/backups/<date>-restored-data.ldif`.
- **F11** `tests/run.sh` › broken_restore_refused, database_kept_after_broken_restore, two_restore_files_refused — a broken file stops the start and leaves the directory as it was, two files are refused (regression: the old image deleted the directory before it tried the restore).
- **F12** `tests/run.sh` › init_script_with_custom_schema, init_script_again_on_restart — `example/init.ldif` and `example/schemas/custom.schema` give `uid=user1` with `userAccountControl`, and a restart that applies the file again keeps the server running.
- **F13** `tests/run.sh` › debug_default_logs_operations — the default level logs the bind of the administrator.
- **F14** `tests/run.sh` › ldaps_tls, starttls_tls, ldaps_tls-flat, starttls_tls-flat, no_ldaps_without_certificate, tls_1_2_minimum, unreadable_key_named — both certificate layouts serve verified LDAPS on 636 and StartTLS on 389, a server without a certificate serves no LDAPS, TLS 1.2 is verified and TLS 1.1 not negotiated, and an unreadable key stops the container with a message that names it (regression: the old image served no LDAPS for the layout `/ssl/<domain>.*`).
- **F15** `tests/run.sh` › image_healthcheck_healthy, healthcheck_refuses_wrong_password, healthcheck_with_stored_password — a service without a compose healthcheck turns healthy, a wrong password reports unhealthy.
- **F16** `tests/run.sh` › stops_cleanly — `docker stop` ends the container with exit status 0.
- **F20** `tests/run.sh` › maxsize_default — the configuration carries `maxsize 10737418240`.
- **F21** `tests/run.sh` › build_argument_overlays — an image built with `overlays=openldap-overlay-unique` carries `unique.so`.
- **F22** `tests/run.sh` › custom_schema_inline_configured, custom_schema_default_unset, init_ldif_with_inline_schema, init_ldif_again_on_restart, init_ldif_default_unset — `example/docker-compose.yaml` as delivered, with `INIT_LDIF` and `CUSTOM_SCHEMA` inline and no mount: `slapd.conf` includes `/run/openldap/custom.schema`, `uid=user1` carries `userAccountControl` of that schema, a restart that applies the text again keeps the server running; a server without the two variables includes no inline schema and applies no `INIT_LDIF`.

## Config validation (`tests/config-validation.sh`)

- **F1** reject_domain_missing, reject_domain_bad, reject_domain_injection, reject_domain_empty_label — a missing or malformed `DOMAIN` stops the container.
- **F17** reject_password_line_break, reject_debug_bad, reject_maxsize_bad, reject_access_rules_injection, reject_access_rules_bad, reject_indexes_injection, reject_indexes_bad, reject_memberof_bad, reject_schemas_unknown, reject_schemas_path, reject_custom_schemas_relative, reject_init_script_relative — every unusable value stops the container with `invalid <VARIABLE>`.
- **F17** accept_defaults, accept_explicit_values, accept_every_shipped_schema — the defaults, a password with spaces, quotes and backslash, the old README form of `INDEXES` and every schema the image ships pass, each only on exit 1 of the isolated run with the `health check:` diagnostic.
- **F17** `tests/config-validation-contract.sh` › killed_run_without_output_fails, failed_run_without_diagnostic_fails, exit_0_fails, error_output_fails, expected_outcome_passes — with a fake `docker`, an acceptance case of `config-validation.sh` fails on exit 137 with empty output, on exit 1 without the diagnostic, on exit 0 and on `**** ERROR:` output, and passes on exit 1 with the diagnostic (regression: every status except 124 to 127 with quiet output passed).

- **F22** reject_init_ldif_control, reject_custom_schema_injection, reject_custom_schema_include, reject_custom_schema_indented_first, accept_inline_ldif_and_schema — `INIT_LDIF` with a control character and `CUSTOM_SCHEMA` with a `rootpw` line, an `include` or an indented line before the first definition stop the container; multi-line LDIF and schema text with tabs, CR LF, comments, blank lines and every allowed directive in any case pass.

## Compose contract

- **F23** `tests/compose-contract.sh` › docker-compose_ports_bound, example_ports_bound, selftest_open_port_detected — every port published in `docker-compose.yml` and in `example/docker-compose.yaml` names `${BIND_ADDRESS:-127.0.0.1}`, and an entry without a bind address is detected.

## Image contract

- **F18** `tests/image-contract.sh` › no sh, no bash, no busybox, no perl — the image is headless.

## Workflow contract

- **F19** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.

## Runner contracts

These contracts check the test tools with synthetic Docker results; they do not replace the real image and E2E checks. Run them with `npm run test:ownership`.

- `tests/stack-ownership.sh` checks the actual runner and cleanup helpers with a fake Docker command. Failed container, volume or network listings, foreign owners, missing owner labels and mixed ownership leave the stack untouched. The volume/network cases include stacks with no containers and a successful cleanup control for owned resources. A held lock prevents a second invocation from changing the stack.
- `tests/stack-ownership.sh` checks that failed initial cleanup stops startup, successful cleanup preserves a successful result, failed final cleanup makes a successful run fail, and an existing failure keeps its exit status. Image lookup failure is distinct from a successful empty listing; cleanup removes only the test image tags it owns.
- `tests/with-image.sh` builds the private image used by the image contract and removes its tag after success or failure. The ownership suite checks build failure, contract exit status, failed cleanup and the lock held through the operation. The E2E runner builds and tests its own image tags.
- The E2E LDAP client and initialisation fixture run as `ldap`; the runner also removes its own client, initialisation and overlays-build image tags. Failed helper-image lookup or removal fails cleanup.
- `tests/config-validation-contract.sh` exercises the real validation script with fake Docker results. An accepted configuration requires exit `1` with the expected health-check diagnostic; exit `0`, a signal, an unexplained failure and an error diagnostic fail the acceptance case.
- **F18** `tests/stack-ownership.sh` exercises Docker statuses `127`, `126`, `125` and `0` through the interpreter probes of `tests/image-contract.sh`. Only `127` proves absence; a runnable program or a failed probe fails the headless check.

### Image check cleanup

The image wrapper registers EXIT, INT and TERM handlers before building. It waits for its active build or check child before cleanup; a parent-only signal can therefore wait for that child to finish. Cleanup ignores further INT and TERM signals and holds the checkout lock until it finishes. Only a successful empty image listing establishes absence. A failed lookup or removal fails an otherwise successful run and preserves an existing failure or signal status.

The source handles INT with exit 130 and TERM with exit 143. The following `tests/stack-ownership.sh` cases exercise TERM and ordinary failures through the actual wrapper with a fake Docker command:

| Case | Required observation |
| --- | --- |
| `term_during_the_build_ends_with_143_and_leaves_no_tag` | TERM during the delayed fake build produces exit 143, removes the private tag and records its removal. |
| `term_during_the_contract_ends_with_143_and_leaves_no_tag` | With a long-running check configured, the timed TERM produces exit 143 and leaves no private tag. |
| `failed_removal_during_an_interrupt_is_reported_and_keeps_143` | Failed removal reports its cause, retains the tag and preserves exit 143. |
| `failed_lookup_during_an_interrupt_is_reported_and_keeps_143` | Failed lookup reports its cause, retains the tag and preserves exit 143. |
| `failed_check_keeps_its_status_and_leaves_no_tag` | A check exiting 3 keeps that status and removes its private tag. |
| `failed_lookup_turns_a_green_check_red` | Failed lookup changes a successful check to exit 1 and reports the cause. |
| `traps_are_what_removes_the_tag_after_an_interrupt` | The interrupted wrapper copy without registered traps leaves its tag, establishing the cleanup control's negative case. |

The interruption cases use `timeout` to send TERM to the process group after two seconds. The long-running-check case has no explicit check-entry marker, so its timing does not establish check entry under every scheduling delay. These seven cases do not exercise INT/130 or a repeated signal during cleanup; those handlers are described from the source.

Run the full regression with `npm test`; individual groups have their own package.json scripts.
