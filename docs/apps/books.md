# Books and Kindle delivery

Shelfmark is exposed at `https://books.harville.dev` for book discovery and
download. Calibre-Web-Automated (CWA) is the internal library and delivery
service at `https://calibre.int.harville.dev`.

Shelfmark writes each completed download into a per-user folder in CWA's ingest
directory (`/books/{User}` in Shelfmark, `/cwa-book-ingest/<user>/` in CWA).
CWA imports it into the Calibre library and emails it to that user's Kindle.
CWA only auto-sends a book from a user's folder to the CWA user of the same
name, so each person receives only the books they downloaded.

## Kindle delivery is managed in Git

CWA cannot read mail settings from the environment, so the `cwa-config`
initContainer (`app/scripts/cwa_config.py`) writes them into CWA's `app.db`
before CWA starts, on every pod start. Git wins: changes made in CWA's admin UI
to the mail server or to eReader addresses are reset on the next restart.

- **Mail server:** the `SMTP_*` env on the initContainer in
  `app/deployment.yaml` (Cloudflare Email, sender `SMTP_FROM`). The password
  is the SOPS-encrypted `cloudflare-smtp` token, encrypted into `app.db` with
  CWA's own key.
- **Recipients:** `app/kindle-recipients.sops.yaml`, a JSON map from Shelfmark
  username to one address or a list of addresses. Each entry becomes a
  delivery-only CWA user (no roles, random password) with auto-send on. A user
  missing from the map gets no automatic delivery; their books still land in
  the library.

## Adding someone

Every step is in Git or in the person's own accounts; nothing is configured in
CWA's or Shelfmark's admin pages.

1. **Give them access.** In Authentik, add them to the **Books Users** group.
2. **Have them sign in once** at `https://books.harville.dev`. Shelfmark creates
   their user on first login.
3. **Get their exact Shelfmark username.** In Shelfmark: Settings → Users. It is
   their Authentik username. It must match exactly (case does not matter): a
   typo means their books still reach the library but never their Kindle.
4. **Get their Kindle address.** On Amazon: Content & Devices → Devices → their
   Kindle → Email (ends in `@kindle.com`). The Kindle app on a phone has its own
   address under the same page.
5. **Approve the sender.** In *their* Amazon account: Content & Devices →
   Preferences → Personal Document Settings → Approved Personal Document E-mail
   List → add the sender address, `SMTP_FROM` in `app/deployment.yaml`. Amazon
   drops mail from any sender not on that list without telling anyone, so
   skipping this step looks like a delivery bug.
6. **Add them to the recipients secret** from the main checkout (worktrees have
   no `.agekey`):

   ```bash
   export SOPS_AGE_KEY_FILE=$PWD/.agekey
   sops apps/media/books/app/kindle-recipients.sops.yaml
   ```

   `sops` opens the decrypted file in your editor and re-encrypts it on save.
   Add an entry to the `recipients.json` object. A value is one address or a
   list (for example a Kindle and the Kindle app):

   ```json
   {"reader1": "reader1_xyz@kindle.com", "reader2": ["reader2_a@kindle.com", "reader2_b@kindle.com"]}
   ```

   The value must stay valid JSON. Before committing, check it still decrypts
   and parses:

   ```bash
   sops -d --extract '["stringData"]["recipients.json"]' \
     apps/media/books/app/kindle-recipients.sops.yaml | python3 -m json.tool
   ```

7. **Commit, open a PR and merge.** Flux applies the secret, Reloader restarts
   the books pod, and the initContainer creates their delivery user.
8. **Check it applied:**

   ```bash
   kubectl -n media logs deploy/books -c cwa-config
   ```

   expect `created delivery user <name> with auto-send on`. Then have them
   download a small public-domain book and confirm it arrives (CWA waits
   `auto_send_delay_minutes`, 5 by default, before sending).

To remove someone, delete their entry the same way. Their CWA user stays, with
no address and auto-send off.

## Troubleshooting delivery

- **`cwa-config` logged `ERROR: settings NOT applied`.** The script fails soft:
  it exits 0 so CWA and Shelfmark still start (they share the pod), and CWA
  keeps its previous settings. Common causes are invalid JSON in the recipients
  file or a CWA upgrade that changed `app.db`'s schema. Fix the cause and
  restart the pod: `kubectl -n media rollout restart deploy/books`.
- **The book is in the library but never arrived.** In CWA (Admin → Tasks),
  look for the auto-send task. "too large" means the file is over the 18 MiB
  cap. No task at all means the book was not in a folder named after a
  recipient: check `/cwa-book-ingest/` and the username in the recipients file.
  A task that succeeded with nothing on the Kindle almost always means the
  `SMTP_FROM` address is not an approved sender in that Amazon account.
- **A book went to everyone's Kindle.** `CWA_INGEST_BATCH` must stay `"0"` on
  the CWA container. CWA 5.0.0's batch importer forgets which reader's folder a
  book came from and sends it to every recipient.
- **A setting changed in CWA's UI went back.** Expected: mail settings and
  eReader addresses are owned by Git and re-applied on every restart.

## Troubleshooting IRC downloads

- **A download ends with "No response from bot" and the log says `Ignoring DCC
  offer from unexpected sender`.** The bot answered under another nick. The
  `shelfmark-bot-nick` initContainer (`app/scripts/shelfmark_bot_nick.py`)
  already accepts a bot on its fallback nick, such as `Bsk-` for `Bsk`, while it
  holds operator or voice status in the channel. Pick another source for any
  other name.
- **`shelfmark-bot-nick` logged `ERROR: patch NOT applied`.** A Shelfmark upgrade
  changed the check. Shelfmark still runs, with its own strict check. Update the
  script, or remove it if Shelfmark now accepts fallback nicks.

## Monitoring and alerts

Everything below emails the homelab alert address through Alertmanager, again
when it clears. Rules are in `app/monitoring.yaml`; the Grafana dashboard is
**Homelab / Books** in Grafana.

| Alert | Fires when | First thing to check |
| --- | --- | --- |
| `BooksSiteDown` (critical) | An uptime check fails for 5 min: the public URL `books.harville.dev/api/health`, or the Shelfmark or Calibre-Web Service | Public only: Traefik, DNS or the certificate. All three: the pod. |
| `BooksPodUnavailable` (critical) | The books pod is not ready for 10 min | `kubectl -n media describe pod -l app.kubernetes.io/name=books` |
| `BooksContainerRestarting` | A container restarts more than twice in 30 min | `kubectl -n media logs deploy/books -c <container> --previous` |
| `BooksDownloaderUnavailable` | Prowlarr or qBittorrent is down for 15 min (the IRC tab still works) | Their pods in `media` |
| `BooksKindleEmailFailed` | CWA logged an SMTP error sending to a Kindle | CWA → Admin → Tasks; the token in `cloudflare-smtp` |
| `BooksKindleConfigNotApplied` | `cwa-config` could not apply the Git settings | `kubectl -n media logs deploy/books -c cwa-config` |
| `BooksProbesMissing` | No uptime results for 15 min, so `BooksSiteDown` cannot fire | The `blackbox-exporter` pod in `monitoring` |

`BooksKindleEmailFailed` matches errors of `cps.tasks.mail`, which the log
attributes to `worker.py:258`. A forgotten password of a user without an email
address logs `'NoneType' object is not iterable` there too. That isn't a Kindle
send, so the rule leaves out that line.

The first two log-based alerts come from Loki's ruler, so they can lag by a
minute or two. A one-off `BooksKindleConfigNotApplied` straight after a change
to the recipients secret can be a race: the pod started before Flux had
decrypted the new secret. Reloader restarts the pod once the decrypted secret
lands, so check that the newest `cwa-config` log says `configured`.

Two failures are not alerted because CWA does not log them: a book larger than
18 MiB, and a book with no Kindle-compatible format. CWA marks both as a failed
task in Admin → Tasks without sending.

### Debugging with logs

The **Homelab / Books** dashboard has one log panel per stage:

1. **Downloads (Shelfmark):** the request, the IRC or Prowlarr transfer, and the
   copy into the reader's ingest folder.
2. **Kindle delivery (Calibre-Web):** the import and the auto-send, including
   which reader's folder it came from.
3. **Git-managed settings (cwa-config):** what the initContainer applied.
4. **All books logs:** everything, with a search box.

Logs are kept for 14 days. From a terminal:

```bash
kubectl -n media logs deploy/books -c shelfmark --since=1h
kubectl -n media logs deploy/books -c calibre-web-automated --since=1h
kubectl -n media logs deploy/books -c cwa-config
```

## First-run setup

1. In Authentik, add the intended user to **Books Users**. Authentik admins also
   retain access. Shelfmark automatically creates the local user at first login.
2. As an Authentik admin, sign in at `https://books.harville.dev` and configure
   only lawful, authorized content sources in Shelfmark's administration UI.
   Leave **Enable Requests** off; the deployment pins that setting off so regular
   users download directly instead of entering an approval queue.
3. Have the intended user sign in once and confirm a search result offers a
   direct download action.
4. From the LAN, open `https://calibre.int.harville.dev`, complete CWA's initial
   library setup, and change any bootstrap administrator password immediately.
5. Add each reader as described in "Adding someone".

## Operational constraints

Cloudflare Email Service limits the complete SMTP message, including MIME
encoding and headers, to 25 MiB. Base64 adds about a third, so the initContainer
caps CWA's attachment size at 18 MiB; larger books import but are not sent.
Check CWA's task log when an import succeeds but Kindle delivery does not.

Shelfmark's download sources are IRCHighway `#ebooks` (IRC) and Prowlarr,
limited to the indexers that return ebooks (`PROWLARR_INDEXERS`, by Prowlarr
indexer ID; add an ID there when adding a book indexer). Anna's Archive (Direct
Download) is off: its search sits behind a DDoS-Guard challenge Shelfmark's
bypasser cannot solve.

Network exposure differs by source. Torrents go through qBittorrent, whose
traffic leaves through its gluetun NordVPN sidecar. IRC searches and DCC
transfers come from the Shelfmark container itself and leave from the home IP.
IRC transfers only download (they never upload), unlike torrents, which seed.

Shelfmark runs in Universal search mode with Hardcover as the metadata
provider, pinned by the `SEARCH_MODE` and `METADATA_PROVIDER` environment
variables. Searches query Hardcover first and look for releases only when a
user opens a book, so a slow or blocked release source doesn't stall the
search page. `RELEASE_SEARCH_TIMEOUT` caps one release search at 90 seconds
instead of the default 300. Environment values override the admin UI.

The `books-oidc`, `cloudflare-smtp` and `books-kindle-recipients` Secrets are
SOPS/age encrypted in Git; Kindle addresses are never committed in plain text.
