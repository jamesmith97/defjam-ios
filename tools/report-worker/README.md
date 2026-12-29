# Bug reports

The Cloudflare Worker behind **แจ้งบัค** in the launcher, the same one as in the author's WWE 2K17 port. It keeps the newest 180 reports for up to 60 days.

- Worker `defjam-reports`, with the D1 database `defjam-reports` bound as `DB`. Its address is not in this repository: `build.yml` reads it from `disc/report-url.txt` in the branch `disc` of the private repository and `app.sh` puts it in the app's Info.plist. An app built without it opens the share sheet with the logs instead.
- To set up another one, create the database from [schema.sql](schema.sql), then deploy [worker.js](worker.js) with that binding.
- List the reports in the database's console in the Cloudflare dashboard: `SELECT id, datetime(at / 1000, 'unixepoch', '+7 hours') AS time, build, model, ios, kind, note, key FROM reports ORDER BY id DESC;` Then open `/report/<key>` on the Worker for the log, and `/report/<key>/0` for the first picture. Whoever has that address can read the report.
