# Nesax Platform IaC Demo

A small infrastructure-automation portfolio project for a Platform Specialist (IaC) interview. It demonstrates declarative VM provisioning, configuration management, operational scripting, monitoring-friendly health checks, and validation-only CI.

**This is a learning project, not production infrastructure.** All inventory names are reserved `.invalid` names, the committed OpenTofu example uses DHCP, and the Kubernetes image is intentionally non-resolvable. No Proxmox, Ansible, Kubernetes, systemd, or backup deployment is performed by this repository's automation. OpenTofu `apply` is intentionally neither documented as a workflow nor executed.

A Czech interview script and question bank are in [`docs/interview-demo.md`](docs/interview-demo.md).

## Architecture

```text
                         validation-only GitHub Actions
                                       |
                 +---------------------+---------------------+
                 |                     |                     |
            OpenTofu                Ansible               Python
                 |                     |                     |
       Proxmox API (TLS verified)      | SSH + sudo          +-- disk
                 |                     |                     +-- memory
       cloud-init VM template          |                     +-- systemd services
                 |                     |
          cloned demo VMs              +-- common baseline
                                       +-- SSH hardening
                                       +-- node exporter

       Bash: PostgreSQL dump -> archive validation -> optional isolated restore
                            -> atomic publish -> prefix-scoped retention
       Bash: read-only Linux health summary
```

## Repository layout

```text
opentofu/                 Proxmox VM clones and cloud-init configuration
ansible/                  Demo inventory, guarded playbook, and three roles
scripts/                  PostgreSQL backup and read-only Linux health check
python/healthcheck/       Dependency-free health-check package
python/tests/             Mock-based pytest suite
kubernetes/               Optional Namespace, Deployment, and Service example
systemd/                  Optional backup service and timer
docs/                     Czech interview demonstration guide
.github/workflows/        Validation-only CI
requirements-dev.txt      Pinned Python development tools
pyproject.toml            pytest and Ruff configuration
```

## Prerequisites and local setup

Required for the full local validation suite:

- Linux with Bash, Python 3.12, and pip. The health package itself supports Python 3.11+, but 3.12 keeps Ansible tooling aligned with CI.
- OpenTofu 1.13.11 (configuration requires 1.6 or newer).
- Network access to download Python packages and the bpg/proxmox provider during initial setup.
- Optional lab-only integration tools: PostgreSQL client programs or Docker, `kubectl`, and `systemd-analyze`.

Install the Python tools exactly as CI does:

```bash
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install --requirement requirements-dev.txt
```

ShellCheck must also be installed with the workstation's package manager. No credentials are required for static validation.

## 1. OpenTofu: Proxmox VM clones

The configuration clones a pre-existing cloud-init template with `for_each`. Each map entry defines a stable logical key, VM name and ID, CPU cores, memory, IPv4 settings, and tags. Variables have object types and cross-entry validation for unique names and IDs.

The provider block deliberately contains no endpoint or credentials. Use the provider's documented environment variables:

```bash
export PROXMOX_VE_ENDPOINT='https://proxmox.example.invalid:8006/'
export PROXMOX_VE_API_TOKEN='demo-user@pve!opentofu=REPLACE_WITH_A_LAB_TOKEN'
```

`PROXMOX_VE_API_TOKEN` is the preferred authentication method. The endpoint and token above are placeholders; replace them only for a disposable lab. TLS verification remains enabled (`proxmox_insecure = false`) and the minimum TLS version is 1.3. Do not weaken these settings to hide a certificate error.

The provider is pinned to bpg/proxmox **0.125.2**. The `clone`, `initialization`, `user_account`, `ip_config`, `cpu`, `memory`, `network_device`, `agent`, `insecure`, and environment-variable schemas were checked against the provider's official v0.125.2 documentation:

- <https://github.com/bpg/terraform-provider-proxmox/blob/v0.125.2/docs/index.md>
- <https://github.com/bpg/terraform-provider-proxmox/blob/v0.125.2/docs/resources/virtual_environment_vm.md>
- <https://github.com/bpg/terraform-provider-proxmox/blob/v0.125.2/docs/guides/clone-vm.md>

### Static validation

```bash
cd opentofu
tofu fmt -check -recursive -no-color
tofu init -backend=false -input=false -no-color
tofu validate -no-color
```

Expected successful output:

```text
Success! The configuration is valid.
```

`tofu init` downloads the pinned provider and normally creates `.terraform.lock.hcl`; review generated lock files before committing them. Initialization and validation do not create VMs and do not require a reachable Proxmox endpoint.

### Lab-only plan

```bash
cd opentofu
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars: real lab node/template IDs and your own SSH public key.
tofu plan -var-file=terraform.tfvars -no-color
```

Expected output for the two unchanged example VM definitions, when run against a suitable empty lab state:

```text
Plan: 2 to add, 0 to change, 0 to destroy.
```

That plan result is an example, not a claim of an executed integration test. The template must already exist, its cloud-init disk must be compatible with the selected datastore, and the SSH key placeholder must be replaced. The QEMU agent is disabled by default; enable it only if the template has a working agent. Cloned disk configuration is inherited rather than resized because provider disk overrides can replace inherited settings with schema defaults.

## 2. Ansible: guarded Linux configuration

The example inventory contains two non-resolvable demo hosts. The playbook targets only the `demo` group, never `all`. Before any role runs, assertions require all of the following:

- `demo_environment=true` from the demo inventory.
- An explicit `demo_execution_confirmed=true` extra variable.
- No `prod` marker in the hostname or group names.

The roles use fully qualified modules, privilege escalation at play level, idempotent package/file/service tasks, and handlers for service restarts.

- `common`: Debian-family assertion, apt cache, basic packages, UTC timezone, MOTD, and chrony.
- `ssh_hardening`: an OpenSSH drop-in validated with `sshd -t`, plus restart handler.
- `monitoring`: Prometheus node exporter with a localhost-only listener by default.

### Offline checks

```bash
cd ansible
ansible-inventory --graph
ansible-playbook --syntax-check playbooks/site.yml
ansible-lint
```

Expected successful output includes:

```text
playbook: playbooks/site.yml
```

`ansible-lint` exits with no failures. Inventory output shows `demo-node-1.example.invalid` and `demo-node-2.example.invalid` under `@demo`; these names intentionally cannot be used for a real connection.

### Disposable-host check mode

After replacing the inventory placeholders with a reviewed disposable Debian-family VM:

```bash
cd ansible
ansible-playbook playbooks/site.yml \
  --check --diff \
  --limit demo-node-1.example.invalid \
  --extra-vars demo_execution_confirmed=true
```

Expected output ends with a normal `PLAY RECAP`; changed counts depend on the VM. Omitting `demo_execution_confirmed=true` produces a failed assertion and no role changes. Check mode still connects to the target and is not a substitute for reviewing what a module supports in check mode.

**SSH safety:** password authentication remains enabled and root login defaults to `prohibit-password` to reduce lockout risk. After verifying a second session with key-based sudo access, set `ssh_hardening_password_authentication: "no"` for a stronger lab configuration. The node exporter listens on `localhost:9100` until scrape access and firewall policy are deliberately designed.

Role convergence has not been integration-tested in this repository; use Molecule and disposable VMs before treating the roles as reusable production content.

## 3. Bash operations scripts

### PostgreSQL backup

`backup_postgresql.sh` uses `set -Eeuo pipefail`, a restrictive umask, timestamped logs, `ERR`/`EXIT` traps, and a temporary directory on the destination filesystem. The workflow is:

1. Create a custom-format dump with `pg_dump`.
2. Require a non-empty file and validate its table of contents with `pg_restore --list`.
3. Optionally create a uniquely named temporary database, restore with `--exit-on-error`, run a query, and drop only that database.
4. Atomically move the validated dump into the published backup directory.
5. Remove expired files only when they match the current database's validated backup prefix.

Run only against a disposable PostgreSQL lab with matching client tools:

```bash
PGDATABASE=demo \
PGHOST=localhost \
PGUSER=postgres \
./scripts/backup_postgresql.sh \
  --backup-dir ./backups \
  --retention-days 14 \
  --verify-restore
```

Expected successful log shape:

```text
<UTC timestamp> [INFO] Creating PostgreSQL dump for database: demo
<UTC timestamp> [INFO] Archive table of contents is readable
<UTC timestamp> [INFO] Creating isolated restore verification database: nesax_restore_<...>
<UTC timestamp> [INFO] Isolated restore verification succeeded
<UTC timestamp> [INFO] Published validated backup: <...>/demo-<...>.dump
<UTC timestamp> [INFO] Backup completed successfully
```

The verification database is isolated by a unique name, not by a separate server; use a separate disposable PostgreSQL instance for stronger isolation. The restore option requires `CREATEDB` permission. Credentials are read only through standard PostgreSQL environment variables or client configuration and are never logged. Actual dump and restore behavior is not tested without a PostgreSQL fixture.

For a non-destructive interface check:

```bash
./scripts/backup_postgresql.sh --help
bash -n scripts/backup_postgresql.sh
shellcheck scripts/backup_postgresql.sh
```

### Read-only Linux health check

```bash
./scripts/linux_healthcheck.sh --service ssh
bash -n scripts/linux_healthcheck.sh
shellcheck scripts/linux_healthcheck.sh
```

Expected output shape:

```text
== System ==
Host: demo-host
Kernel: Linux <...>
== Filesystems ==
OK: disk / usage is <...>%
== Memory ==
OK: memory usage is <...>%
== Services ==
OK: ssh is active
Overall status: 0
```

It reads `df`, `free`, `uptime`, `/proc/loadavg`, and `systemctl is-active`; it does not modify files or services. Exit codes are `0` healthy, `1` warning, `2` critical, and `3` usage error.

## 4. Python health checker

The package uses only the Python standard library. It checks disk usage, Linux memory, and optional systemd services. Output is a versioned JSON document suitable for logs or monitoring ingestion.

```bash
PYTHONPATH=python python3 -m healthcheck \
  --disk-path / \
  --service ssh \
  --pretty
```

Expected JSON shape:

```json
{
  "schema_version": 1,
  "generated_at": "<UTC ISO-8601 timestamp>",
  "hostname": "demo-host",
  "overall_status": "ok",
  "checks": [
    {
      "name": "disk:/",
      "status": "ok",
      "message": "Disk usage for / is 40.0%",
      "details": {"used_percent": 40.0}
    }
  ]
}
```

Actual output also contains disk byte counts, memory, and requested service results. Exit codes are `0` for ok, `1` for warning, `2` for critical, and `3` for a runtime/check error. The CLI itself uses argparse exit code `2` for invalid command-line syntax.

Run offline quality checks:

```bash
ruff check python
ruff format --check python
python -m pytest -q
```

Expected test result:

```text
14 passed
```

Tests mock disk, memory, and service calls; they do not require root, systemd, or a particular host state.

## 5. Optional conceptual examples

### Kubernetes

`kubernetes/demo-application.yaml` contains a Namespace, a two-replica Deployment, and a ClusterIP Service. It demonstrates CPU/memory requests and limits, readiness and liveness probes, non-root execution, dropped capabilities, a read-only root filesystem, and no service-account token mount.

On a disposable cluster with the placeholder image replaced by a real lab image:

```bash
kubectl apply --dry-run=server -f kubernetes/demo-application.yaml
```

Expected output shape:

```text
namespace/nesax-demo created (server dry run)
deployment.apps/health-api created (server dry run)
service/health-api created (server dry run)
```

This was not deployed or server-dry-run tested. The `.invalid` registry intentionally prevents accidental image pulls; readiness/liveness behavior requires an application that actually serves `/healthz` on port 8080.

### systemd

`nesax-postgresql-backup.service` runs the backup as `postgres` with sandboxing and an explicit writable backup path. The timer runs daily at 02:30 with a randomized delay and catches missed runs.

Static checks:

```bash
systemd-analyze verify \
  systemd/nesax-postgresql-backup.service \
  systemd/nesax-postgresql-backup.timer
systemd-analyze calendar '*-*-* 02:30:00'
```

A clean unit verification normally produces no output. On a workstation, verification may warn that `/opt/nesax-demo/scripts/backup_postgresql.sh`, the `postgres` account, or the backup directory does not exist; those are installation prerequisites, not silently ignored failures. No unit was installed, started, or enabled, and timer execution is untested.

## 6. GitHub Actions

`.github/workflows/validate.yml` runs four independent jobs with `contents: read` permission:

1. OpenTofu formatting, backend-free initialization, and validation.
2. Ansible syntax checking and ansible-lint.
3. Bash syntax checking and ShellCheck.
4. Ruff lint/format checks and pytest.

Actions are pinned to full commit SHAs, Python tools and the provider are version-pinned, and OpenTofu is pinned to 1.13.11. There are no deployment jobs, production secrets, cloud credentials, or remote-state mutations. Provider initialization is the only infrastructure-related network dependency in CI.

## Tested functionality versus conceptual examples

| Component | Offline verification in this repository | Requires an external lab and is not claimed as tested |
| --- | --- | --- |
| OpenTofu | Format, provider initialization, schema validation | Plan against Proxmox, clone creation, cloud-init boot, guest networking |
| Ansible | Inventory parse, playbook syntax, ansible-lint | Package installation, service convergence, SSH validation, handlers |
| PostgreSQL backup | Bash syntax, ShellCheck, help path, mocked workflows, and an isolated Docker PostgreSQL dump/restore/data verification | Production-sized dumps, scheduled operation, and server-side permissions |
| Linux health check | Bash syntax, ShellCheck, read-only local execution | Service-specific results on other distributions |
| Python checker | Ruff, 14 mocked unit tests, CLI behavior covered by tests | Distribution-specific service names and operational alert integration |
| Kubernetes | YAML/static inspection only | API validation, image availability, probes, scheduling, Service connectivity |
| systemd | Unit verification with a temporary script path; calendar parsing | Installation-path verification, sandbox compatibility, scheduled backup execution |
| GitHub Actions | Workflow definition reviewed locally | Hosted-runner execution until the workflow is pushed in a separate explicit step |

### Local verification snapshot (2026-12-17)

- OpenTofu 1.13.11: formatting passed; signed bpg/proxmox 0.125.2 initialized and its `.terraform.lock.hcl` retained; `tofu validate` passed.
- Ansible 2.21.7 on Python 3.12: inventory graph parsed; playbook syntax check passed; ansible-lint production profile passed with 0 failures and 0 warnings.
- Bash: `bash -n` and ShellCheck 0.11.0 passed. The read-only health check executed and returned 2 because this workstation's `/home` filesystem exceeded the critical threshold; that is host state, not a script failure. Mocked command failures also returned 2.
- Backup script: mocked clients verified failure handling; an isolated Docker PostgreSQL 16 run verified dump publication, isolated restore, restored rows, and prefix-scoped retention.
- Python: Ruff 0.17.6 lint/format checks passed; pytest reported 14 passed; a real CLI run produced valid JSON.
- YAML/workflow: Kubernetes YAML parsed as Namespace + Deployment + Service; actionlint and yamllint passed.
- systemd: unit syntax verified after substituting an existing temporary script path. Direct verification correctly reports the uninstalled `/opt/nesax-demo` prerequisite. Hosted GitHub Actions, `kubectl`, real Proxmox, and real managed VMs were not exercised.

## Key implementation decisions

- **`for_each` over `count`:** logical map keys keep OpenTofu resource addresses stable when entries are added or removed.
- **Exact provider and CI pins:** reproducible validation reduces surprise changes; upgrades should be deliberate pull requests.
- **Environment-based authentication:** no API token, password, SSH private key, or Proxmox endpoint is committed.
- **Secure defaults:** TLS verification and TLS 1.3 stay enabled; the guest agent and monitoring exposure are opt-in/restricted; Ansible requires explicit demo confirmation.
- **Template contract over disk overrides:** the cloud-init template owns disk layout, avoiding accidental replacement of inherited disk settings.
- **Backups are not published on dump success alone:** archive readability and optional isolated restore verification happen before atomic publication.
- **Narrow retention:** rotation matches one database prefix in one validated directory rather than recursively deleting by age.
- **Monitoring-friendly health checks:** JSON has a schema version and severity aggregation; exit codes distinguish warning, critical, and execution failure.
- **Small abstractions:** three focused Ansible roles and one Python package avoid a custom framework for a portfolio-sized problem.

Production hardening would additionally require remote state with locking, secret management, provider permission scoping, policy checks, Molecule integration tests, off-site immutable backups, restore drills, alert routing, and change-management controls.

## Czech interview talking points

- **Proč OpenTofu:** „Volím OpenTofu kvůli otevřenému ekosystému a kompatibilitě s Terraform jazykem. Provider i verze CI nástrojů fixuji, aby byla validace reprodukovatelná.“
- **`for_each` versus `count`:** „Mapa s logickými klíči zabraňuje přečíslování resource adres při odebrání prostřední VM. Změna se tak týká jen správného prostředku.“
- **Cloud-init template jako kontrakt:** „Šablona musí mít připravený cloud-init, disk a případně QEMU agenta. Agenta neschovávám za výchozí `true`, protože by provider mohl zbytečně čekat na IP adresu.“
- **Bezpečné přihlašování:** „API token předávám proměnnou prostředí, ne do tfvars v Gitu. TLS ověření je zapnuté; chybný certifikát řeším certifikátem, ne vypnutím kontroly.“
- **Idempotence v Ansible:** „Moduly `apt`, `template` a `service` hlásí změnu jen při reálném rozdílu. Restart služby spouštím handlerem pouze po změně konfigurace.“
- **SSH bez lockoutu:** „Nejdřív ověřím klíč a sudo v druhé session, teprve potom vypnu heslo. V bezpečném demo defaultu ponechávám `prohibit-password` pro roota.“
- **Záloha versus obnovitelná záloha:** „Samotný `pg_dump` nepostačuje. Před publikací kontroluji archiv a volitelně dělám restore do unikátní testovací databáze. Retence maže jen soubory jednoho prefixu.“
- **Exit kódy pro monitoring:** „JSON je určené člověku i automatizaci. Stav warning je 1, critical 2 a technická chyba kontroly 3, aby šla oddělit nepřipravenost od skutečného critical stavu.“
- **Prevence produkčního spuštění:** „Playbook necílí na `all`, vyžaduje demo inventory a samostatné potvrzení. CI neobsahuje žádné produkční credentials ani deployment job.“
- **Co bych doplnil v produkci:** „Vzdálený state se zamykáním, secrets manager, Molecule testy, off-site immutable zálohy, pravidelné restore testy, alerting a postupné rollouty s code review.“

## Safety notes

No real infrastructure is required to review or test this project. Keep the reserved hostnames and image until a disposable lab is deliberately configured. Review every variable and generated plan, use least-privilege lab credentials, and never point the examples at production systems.
