# 02 — Authentication & Backends

Colab CLI has **two completely distinct authentication layers**. Confusing them is the most common mistake when operating or automating the CLI:

1. **CLI-to-Colab Control Plane (`--auth={oauth2,adc}`)**: Authenticates your local `colab` process to Google's Colab backend APIs so it can create, list, and stop VMs.
2. **VM-Side GCP Credentials (`colab auth`)**: Injects user GCP credentials *inside* the running Colab kernel so Python code on the VM can access GCS, BigQuery, or other GCP APIs.

> [!IMPORTANT]
> Never run `colab auth` to fix a CLI-side `401` or `403` error on commands like `colab new` or `colab sessions`. Those errors come from the local CLI credentials configured via `--auth=oauth2` or `--auth=adc`.

---

## CLI Authentication Modes

Select the mode with the global `--auth` flag **before** the subcommand (e.g., `colab --auth=adc sessions`):

### 1. OAuth2 (`--auth=oauth2`, Default)
Implemented in [`src/colab_cli/auth.py`](../src/colab_cli/auth.py):
- **Client Config**: Reads `-c / --client-oauth-config` (default `~/.colab-cli-oauth-config.json`), falling back to the bundled [`src/colab_cli/oauth_config.json`](../src/colab_cli/oauth_config.json) via `importlib.resources`.
- **Remote Copy-Paste Flow (`_run_remote_flow`)**: Instead of a localhost redirect server or the deprecated OOB flow, `colab` sets `redirect_uri="https://sdk.cloud.google.com/applicationdefaultauthcode.html"` and `token_usage="remote"`, prints an authorization URL, and reads the pasted authorization code from `stdin`. This works identically in SSH/headless/container environments.
- **Token Storage**: Cached securely in the OS keyring (`keyring` service `"google-colab-cli"`, username `"oauth_token"`).
  - On Linux (`SecretService`), `_check_linux_keyring_locked()` warns if the keyring collection is locked (`30s` timeout via `_run_with_timeout`).
  - Any legacy plaintext `~/.config/colab-cli/token.json` is automatically migrated into the keyring and deleted on first read.
- **Requested Scopes (`PUBLIC_SCOPES`)**:
  - `openid`
  - `https://www.googleapis.com/auth/userinfo.profile`
  - `https://www.googleapis.com/auth/userinfo.email`
  - `https://www.googleapis.com/auth/cloud-platform`
  - `https://www.googleapis.com/auth/colaboratory`
  - `https://www.googleapis.com/auth/drive.file`
- **Sign out**: Run `colab logout` to remove the cached OAuth2 token from the OS keyring and clear local runtime proxy tokens from `sessions.json` (does not stop running VMs).

### 2. Application Default Credentials (`--auth=adc`)
Uses `google.auth.default(scopes=PUBLIC_SCOPES)`. Recommended for CI, service accounts, GCE/GKE VMs, or headless agent runners.

For **user ADC credentials**, `gcloud auth application-default login` ignores runtime `scopes=` overrides and raises `NotImplementedError` on `with_scopes()`. You must mint ADC with all four required scopes explicitly:

```bash
gcloud auth application-default login \
    --scopes=openid,https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/colaboratory
```

Why all four scopes matter:
- `colaboratory` and `userinfo.email`: Required by the Colab session backend (`colab.research.google.com`); omitting them causes HTTP `401`.
- `openid` and `cloud-platform`: Required by `gcloud` itself (omitting `cloud-platform` fails validation).

Service accounts, GCE/GKE metadata credentials, and impersonated credentials receive `PUBLIC_SCOPES` automatically via `creds.with_scopes(PUBLIC_SCOPES)`.

---

## Diagnostic & Probing Commands

| Command | Visibility | Purpose |
| :--- | :--- | :--- |
| `colab whoami` | Hidden from `--help` | Refreshes the active credential (`oauth2` or `adc`), queries `https://oauth2.googleapis.com/tokeninfo`, and prints provider, email, audience, expiry, and granted scopes. |
| `colab test-public-api` | Hidden from `--help` | Performs read-only `GET` probes against both the Public API and Tunnel API, prints `OK`/`FAILED`, and caches `public_api_supported` / `tunnel_api_supported` in `settings.json`. |
| `colab sessions` | Public | Safe read-only check that lists server-side assignments and prunes stale local records. |

---

## Dual Backend Support (Tunnel API vs. Public API)

[`Client`](../src/colab_cli/client.py) supports two control-plane APIs, controlled by `--public-api / --no-public-api`, the `COLAB_CLI_PUBLIC_API` environment variable, or `use_public_api` in `~/.config/colab-cli/settings.json` (in that precedence order):

| Feature | Legacy Tunnel API (**Default**) | Colab Public API (`--public-api`) |
| :--- | :--- | :--- |
| **Base Host** | `https://colab.research.google.com` | `https://colaboratory.googleapis.com` |
| **List Assignments** | `GET /tun/m/assignments` (XSSI-prefixed JSON) | `GET /v1beta/runtimes` (`ListRuntimesResponse`) |
| **Assign / Unassign** | Two-step `GET` (XSRF `X-Goog-Colab-Token`) + `POST /tun/m/assign` / `/tun/m/unassign/{endpoint}` | Tunnel path (see [`docs/public_api_migration_plan.md`](../docs/public_api_migration_plan.md) for ongoing migration details) |
| **Usage / CCU** | `GET /tun/m/ccu-info` | `GET /tun/m/ccu-info` |
| **Auth Hinting** | On `401`/`403`, caches `tunnel_api_supported=false` and suggests `--public-api` if supported. | On `401`/`403`, caches `public_api_supported=false` and suggests `--no-public-api` if supported. |
