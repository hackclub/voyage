# Voyage
🏝️ Welcome to Treasure Island! [Voyage is a YSWS program](https://voyage.hackclub.com) run by @phthallo and @autowattage for teens 13-18 in Hack Club. Explore Treasure Island, complete campaigns with your friends, and earn cool prizes and custom-designed Voyage merch.


<img width="2198" height="776" alt="image" src="https://github.com/user-attachments/assets/ff17781a-b946-499e-9084-d782e8a4cf8e" />




## Local setup

```bash
podman compose -f compose.dev.yml up -d   # or docker compose; postgres on :5432
cp .env.example .env   # fill in what you need, see Environment below
bin/setup               # gems, database, then starts the server on :3000
bin/rails db:seed       # optional demo data, in another shell
```

To become the first admin, sign in once, then promote yourself:

```bash
bin/rails runner 'User.find_by(email: "you@example.com").update!(role: :super_admin)'
```

## Environment

`.env` is gitignored and loaded in development and test only; production uses
real environment variables. Anything marked *credential* is read from
`bin/rails credentials:edit` first and the environment variable second.

| Variable | Meaning |
|---|---|
| `APP_URL` | Origin the app is reached on. Builds every OAuth redirect URI; production checks `Host` against it. |
| `DATABASE_URL` | Production only; overrides the compose `db` service built from `POSTGRES_*`. |
| `HACKCLUB_CLIENT_ID` / `_SECRET`, `HACKCLUB_AUTH_URL` | Hack Club Auth OAuth app credentials and issuer (defaults to production). |
| `HACKCLUB_SCOPES` | Extra OIDC scopes, added to `openid email verification_status`. Only after the app is registered for them. |
| `HACKATIME_CLIENT_ID` / `_SECRET`, `HACKATIME_URL` | Hackatime OAuth app credentials (mark it confidential) and base URL. |
| `LAPSE_CLIENT_ID` / `_SECRET`, `LAPSE_API_URL`, `LAPSE_URL` | Lapse OAuth app credentials (register at lapse.hackclub.com/developer/apps with the callback `APP_URL/auth/lapse/callback`), the API base and the site the links point at. Without them the connect buttons say Lapse is not configured. |
| `HCB_CLIENT_ID` / `_SECRET`, `HCB_URL`, `HCB_ORGANIZATION` | HCB OAuth app credentials (HCB staff register it with the callback `APP_URL/auth/hcb/callback` and the scopes `restricted card_grants:read card_grants:write`), the base URL, and the organization that pays card grants (defaults to `ysws-voyage`). An admin then connects a manager's account on `/admin/config`. Card grants also need the `hcb_card_grants` Flipper flag. |
| `SLACK_BOT_TOKEN` | *credential.* Bot token for DMs and profile lookup. `SLACK_DISABLED=1` runs without one. |
| `AIRTABLE_PAT`, `AIRTABLE_BASE_ID` | *credential (PAT).* One token and base for the participant/shop-transactions export. |
| `AIRTABLE_YSWS_BASE_ID` | The programme's separate YSWS submission base. |
| `AIRTABLE_USERS_TABLE` / `_TRANSACTIONS_TABLE` / `_YSWS_TABLE` / `_FIELD_PREFIX` | Table/column naming overrides. |
| `FRAUD_API_KEY`, `FRAUD_EVENT_ID` | *credential (key).* Telescreen Primary Reviews (the integrity check) event API key; and the event's slug, for the link to a project's fraud review page. |
| `FRAUD_WEBHOOK_SECRET`, `FRAUD_WEBHOOK_TOKEN`, `FRAUD_WEBHOOK_DISABLED` | The secret that inbound webhook signatures are checked against; a token in the webhook URL, read only when no secret is set; or closes that route instead of leaving it open. |
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY` / `_DETERMINISTIC_KEY` / `_KEY_DERIVATION_SALT` | *credential (`active_record_encryption`).* Keys for the Hackatime tokens stored encrypted. Development and test derive stand-ins when neither source has them; every other environment refuses to boot without all three. |
| `APP_HOSTS`, `CANONICAL_HOST_REDIRECT` | Extra hostnames this deployment answers on; redirect mismatched origins (proxy-only). |
| `TRUSTED_PROXIES` | IPs/CIDRs allowed to set `X-Forwarded-For`; the rate limiter keys on the result. |
| `TELESCREEN_URL`, `UNIFIED_DB_URL_PREFIX` | Where an admin reads raw time tracking, and how an Airtable record id becomes a link. |
| `MAGICK_BIN` | ImageMagick binary name/path, for the share-card PNG. |
| `POSTGRES_HOST/_PORT/_USER/_PASSWORD` | Development/test: `compose.dev.yml` already matches the defaults. Production: `POSTGRES_PASSWORD` is required on both `web` and `db` in `compose.yml`. |
| `CSP_REPORT_ONLY` | Reports Content-Security-Policy violations instead of blocking them. |

## License

Voyage is released under the [MIT license](LICENSE).
