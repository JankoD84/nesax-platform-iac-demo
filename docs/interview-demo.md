# Interview demo: Nesax Platform IaC

Tento dokument je praktický průvodce pro prezentaci projektu. Cílem je ukázat, že umím navrhnout malý, čitelný a bezpečně ověřitelný příklad práce s infrastrukturou — a zároveň přesně vysvětlit, co bylo skutečně otestováno a co je pouze konceptuální ukázka.

## 60 sekund – úvod do projektu

„Toto je malý demonstrační projekt pro pozici Platform Specialist zaměřenou na IaC. Ukazuje celý tok od definice infrastruktury po validaci a provozní nástroje: OpenTofu klonuje Proxmox VM z cloud-init šablony, Ansible připravuje společné Linux nastavení, SSH hardening a lokální monitoring, Bash řeší bezpečné PostgreSQL zálohy, Python poskytuje monitorovatelný health-check a GitHub Actions automaticky validují výsledek.

Projekt záměrně nepoužívá produkční data. Endpointy jsou `.invalid`, přihlašovací údaje se předávají pouze přes proměnné prostředí, TLS ověření zůstává zapnuté a playbook nelze omylem spustit bez dvojího potvrzení. Důraz jsem dal na reprodukovatelnost, auditovatelné výsledky a bezpečné výchozí nastavení — žádný `apply`, deployment ani reálný produkční systém se nespustil.“

## 5minutový technický walkthrough

1. **OpenTofu a Proxmox** (`opentofu/`)
   - `versions.tf` fixuje `bpg/proxmox` na `0.125.2` a OpenTofu na `>= 1.6.0, < 2.0.0`.
   - `.terraform.lock.hcl` obsahuje podepsané hashe providera pro reprodukovatelné `tofu init`.
   - `providers.tf` používá autentizaci z prostředí; v kódu není endpoint, token ani heslo.
   - `insecure` je ve výchozím stavu `false` a `min_tls` je `1.3`.
   - `main.tf` vytváří z mapy `var.vms` full clony cloud-init šablony.
   - `for_each` drží stabilní adresy prostředků podle logických klíčů.
   - VM mají CPU, paměť, bridge, volitelný VLAN a cloud-init uživatele s veřejnými klíči.
   - `variables.tf` ověřuje unikátní VM ID, DNS-compatible názvy, celá čísla, rozsahy a IPv4 vstupy.
   - `outputs.tf` vrací ID, jména a nakonfigurované/adresářem zjištěné adresy.

2. **Ansible guardrails** (`ansible/`)
   - Playbook cílí pouze na skupinu `demo`, ne na `all`.
   - `demo_environment` i `demo_execution_confirmed` musí být pravdivé a hostname či skupiny nesmí obsahovat `prod`.
   - Role `common` je záměrně omezená na Debian-family hosty.
   - Role `ssh_hardening` používá drop-in a nechává password authentication zapnutou jako bezpečný default pro demo hosty.
   - Role `monitoring` instaluje node exporter pouze na `localhost:9100`.
   - Restart služeb řeší handlery; `become` je globálně zapnuté pro privilegované kroky.

3. **Bash backup workflow** (`scripts/backup_postgresql.sh`)
   - Skript vytvoří custom-format dump do `mktemp` adresáře ve stejném souborovém systému jako cíl.
   - `pg_restore --list` ověří čitelnost archivu před publikací.
   - `--verify-restore` provede restore do unikátní dočasné databáze, `SELECT 1` ověří připojení a `dropdb` ji zase odstraní.
   - `mv` v rámci stejného filesystemu publikuje archiv atomicky.
   - Retence maže pouze soubory jednoho explicitně validovaného prefixu v nejvýšce jedné úrovni.
   - Nepublikovaný dočasný soubor a vytvořená restore databáze se uklidí přes `trap`.

4. **Bash health-check** (`scripts/linux_healthcheck.sh`)
   - Pouze čte stav: filesystemy, paměť, uptime a volitelně `systemctl is-active`.
   - Návratové kódy jsou `0` OK, `1` warning, `2` critical a `3` usage error.
   - Selhání čtení disků nebo paměti je kritické, ne „falešně zdravé“.

5. **Python health checker** (`python/healthcheck/`)
   - Standard-library-only implementace.
   - `check_service` používá injectable runner, takže testy nemusí sahat na systemd.
   - JSON obsahuje `schema_version`, čas, hostname, jednotlivé checks a agregovaný `overall_status`.
   - Exit kódy mapují monitoring severitu a runtime chyba vrací `3`.

6. **Validační CI** (`.github/workflows/validate.yml`)
   - Zvlášť validuje OpenTofu, Ansible, Bash a Python.
   - Akce jsou pinnuté na commit SHA, tools na verze a job má `contents: read`.
   - Workflow neobsahuje deployment, credentials ani `apply`.

7. **Konceptuální Kubernetes a systemd** (`kubernetes/`, `systemd/`)
   - Kubernetes manifest má resource requests/limits, readiness/liveness probes, non-root a dropped capabilities.
   - systemd service/timer ukazuje, jak by se backup periodicky spouštěl.
   - Tyto artefakty jsou staticky ověřené, ne nasazené.

## Přesné demonstrační příkazy

> Používat pouze na disposable workstationu. Nezadávat produkční údaje ani endpoint. `tofu plan` ani `tofu apply` nejsou součástí demo procedury.

### OpenTofu

```bash
cd opentofu
tofu fmt -check -recursive -no-color
tofu init -backend=false -input=false -no-color
tofu validate -no-color
printf 'var.vms\n' | tofu console -var-file=terraform.tfvars.example
```

Očekávaný výsledek:

```text
Success! The configuration is valid.
```

`terraform.tfvars.example` je pouze struktura příkladu. Veřejný klíč je placeholder a před jakoukoli lab operací se musí nahradit vlastním klíčem.

### Ansible

```bash
cd ansible
ansible-inventory --graph
ansible-playbook --syntax-check playbooks/site.yml
ansible-lint
```

Očekávaný výsledek:

```text
playbook: playbooks/site.yml
Passed: 0 failure(s), 0 warning(s)
```

### Bash validace

```bash
bash -n scripts/*.sh
shellcheck scripts/*.sh
./scripts/linux_healthcheck.sh
```

Health-check může skončit `1` nebo `2`, pokud má lokální host vysoké využití disku nebo paměti. To není chyba skriptu; kontrolovat stav můžeme přes:

```bash
echo $?
```

### Python

```bash
python -m pip install --requirement requirements-dev.txt
ruff check python
ruff format --check python
python -m pytest -q
PYTHONPATH=python python -m healthcheck --pretty
```

Očekávaný výsledek testů:

```text
14 passed
```

CLI výstup je JSON s `schema_version`, `overall_status` a seznamem `checks`.

### Reálná PostgreSQL integrace v disposable Dockeru

Tyto příkazy používají lokální image, nepublikují port a uklidí kontejner i dočasný adresář:

```bash
PG_IT_DIR="$(mktemp -d /tmp/nesax-pg-demo.XXXXXXXX)"
PG_PASSWORD="$(openssl rand -hex 24)"
PG_CONTAINER="nesax-pg-demo-$(date +%s)"
PG_IMAGE='postgres@sha256:f1c3376c26f2609ab9f29f71f824103fe2fcd8ee0346485cb6122a4f93df6f94'

mkdir -p "$PG_IT_DIR/backups"

docker run --detach \
  --name "$PG_CONTAINER" \
  --env POSTGRES_USER=demo_admin \
  --env "POSTGRES_PASSWORD=$PG_PASSWORD" \
  --env POSTGRES_DB=demo \
  --health-cmd 'pg_isready -U demo_admin -d demo' \
  --health-interval 1s \
  --health-timeout 3s \
  --health-retries 60 \
  --tmpfs '/var/lib/postgresql/data:rw,noexec,nosuid,size=512m' \
  --volume "$PWD/scripts/backup_postgresql.sh:/backup_postgresql.sh:ro" \
  --volume "$PG_IT_DIR/backups:/backups" \
  "$PG_IMAGE"

until [ "$(docker inspect --format '{{.State.Health.Status}}' "$PG_CONTAINER")" = healthy ]; do
  sleep 1
done

docker exec -i \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  "$PG_CONTAINER" \
  psql --dbname=demo --set=ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE integration_check (id integer PRIMARY KEY, value integer NOT NULL, note text NOT NULL);
INSERT INTO integration_check VALUES
  (1, 7, 'alpha'),
  (2, 35, 'beta'),
  (3, 100, 'gamma');
SQL

docker exec \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  --env PGDATABASE=demo \
  "$PG_CONTAINER" \
  bash /backup_postgresql.sh --verify-restore --backup-dir /backups --retention-days 14

ARCHIVE="$(basename "$(find "$PG_IT_DIR/backups" -maxdepth 1 -name 'demo-*.dump' -print -quit)")"

docker exec \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  "$PG_CONTAINER" \
  createdb restore_check_final

docker exec \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  "$PG_CONTAINER" \
  pg_restore --exit-on-error --no-owner --no-privileges \
    --dbname=restore_check_final "/backups/$ARCHIVE"

docker exec \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  "$PG_CONTAINER" \
  psql --dbname=restore_check_final --tuples-only --no-align \
       --command="SELECT count(*) || ':' || sum(value) || ':' || string_agg(note, ',' ORDER BY id) FROM integration_check;"

docker exec \
  --env PGUSER=demo_admin \
  --env "PGPASSWORD=$PG_PASSWORD" \
  "$PG_CONTAINER" \
  dropdb restore_check_final

docker rm -f "$PG_CONTAINER"
rm -rf -- "$PG_IT_DIR"
```

Skutečný ověřený výstup obnovy byl:

```text
3:142:alpha,beta,gamma
```

Proměnná `PG_CONTAINER` používá timestamp, takže demonstrace nemá mačkat žádný předem existující kontejner.

### YAML, workflow a systemd

```bash
yamllint ansible kubernetes .github
actionlint .github/workflows/validate.yml
systemd-analyze verify \
  systemd/nesax-postgresql-backup.service \
  systemd/nesax-postgresql-backup.timer
systemd-analyze calendar '*-*-* 02:30:00'
```

Na čistém workstationu může `systemd-analyze verify` hlásit chybějící `/opt/nesax-demo/scripts/backup_postgresql.sh`. To je záměrné: jednotky jsou konceptuální a nejsou instalované. Pro samotnou syntaxi lze použít dočasnou kopii s existující cestou ke skriptu.

## Důležité části implementace

- `opentofu/main.tf:18-22`: full clone z existující template.
- `opentofu/main.tf:35-49`: cloud-init networking a uživatelský účet s veřejnými klíči.
- `opentofu/variables.tf:96-167`: typed map, unikátní ID/názvy, rozsahy, celá čísla a IPv4 validace.
- `opentofu/providers.tf:1-4`: TLS kontrola zapnutá a `min_tls = "1.3"`.
- `ansible/playbooks/site.yml:9-19`: dvoustupňová pojistka proti spuštění mimo demo inventory.
- `ansible/roles/ssh_hardening/templates/sshd_hardening.conf.j2`: bezpečné drop-in nastavení bez vypnutí password authentication.
- `scripts/backup_postgresql.sh:45-66`: cleanup trap pro dočasnou databázi a soubor.
- `scripts/backup_postgresql.sh:74-98`: izolovaný restore a dočištění.
- `scripts/backup_postgresql.sh:100-111`: retention omezená na validovaný prefix.
- `scripts/backup_postgresql.sh:183-187`: atomická publikace pouze po validaci.
- `python/healthcheck/core.py:111-138`: injectable `systemctl` runner pro testovatelnost.
- `python/healthcheck/core.py:141-171`: severity aggregation a versioned JSON report.
- `python/healthcheck/cli.py:33-45`: JSON výstup a mapování exit kódů.
- `kubernetes/demo-application.yaml:43-70`: resource limits, probes a container hardening.
- `systemd/nesax-postgresql-backup.service:7-21`: oneshot servis s minimálními sandbox omezeními.

## 20 pravděpodobných technických otázek

1. **Proč OpenTofu a ne Terraform?**
   OpenTofu je otevřený IaC nástroj kompatibilní s HCL. Konfigurace je proto přenositelná a současně demonstruje license-aware rozhodnutí.

2. **Jak zajišťujete reprodukovatelnost providera?**
   `versions.tf` fixuje `bpg/proxmox` na `0.125.2` a `.terraform.lock.hcl` obsahuje stažené podepsané hashe.

3. **Kde jsou uložené credentials?**
   V repozitáři nikde. Provider používá `PROXMOX_VE_*` proměnné a PostgreSQL standardní `PG*` proměnné.

4. **Je TLS ověření vypnuté?**
   Ne. `proxmox_insecure` je `false` a minimální TLS je 1.3. Chybu certifikátu je správné řešit certifikátem, ne vypnutím ověření.

5. **Proč `for_each` místo `count`?**
   Mapový klíč vytváří stabilní adresy zdrojů. Přidání nebo odebrání VM nereorganizuje číselné indexy ostatních prostředků.

6. **Proč používáte DHCP v příkladech?**
   Aby se do Gitu nedostaly reálné IP adresy a aby demo vyžadovalo minimum síťové konfigurace. Statická adresa se podporuje jako explicitní input.

7. **Jak je řešený QEMU guest agent?**
   Výchozí hodnota je `false`, protože template musí agenta skutečně obsahovat. `reported_ipv4_addresses` je v takovém případě prázdné.

8. **Jak zamezujete collision VM ID?**
   `vms` validation kontroluje rozsah, celé číslo a unikátnost `vm_id` i `name` napříč mapou.

9. **Jak playbook brání produkčnímu spuštění?**
   Cílí na `demo`, vyžaduje `demo_environment`, separátní `demo_execution_confirmed` a kontroluje skupiny/hostname na `prod`.

10. **Jak zajišťujete idempotenci v Ansible?**
    Používají se deklarativní moduly `apt`, `copy`, `template`, `file` a `service`; změna se hlásí pouze při skutečném rozdílu.

11. **Proč necháváte SSH password authentication zapnutou?**
    Jako bezpečnější demo default proti lockoutu. Root login je `prohibit-password`; po ověření klíčů a sudo lze heslo vypnout.

12. **K čemu slouží handlery?**
    Restartují `chrony` nebo `ssh` pouze po změně odpovídající konfigurace, ne při každém běhu.

13. **Proč je exporter vázaný na localhost?**
    Monitoring se připraví bez neúmyslného vystavení metrik. Scrape model, firewall a TLS by byly další produkční krok.

14. **Jak je bezpečný backup workflow?**
    Dump vzniká v temp adresáři, archiv se ověří `pg_restore --list`, volitelně se restore-uje izolovaně a teprve potom se atomicky publikuje.

15. **Co přesně kontroluje `--verify-restore`?**
    Vytvoří unikátní databázi, provede `pg_restore --exit-on-error`, ověří připojení `SELECT 1` a testovací databázi smaže.

16. **Jak jste ověřil skutečná data?**
    Disposable PostgreSQL 16 kontejner vytvořil tabulku, backup ji obnovil a dotaz vrátil `3:142:alpha,beta,gamma`.

17. **Co maže retention?**
    Pouze soubory `databaze-*.dump` v maximálně jedné úrovni backup adresáře a starší než nastavený počet dnů.

18. **Proč skript odmítá některé znaky v názvu databáze?**
    Název zároveň určuje bezpečný filename prefix. Bezpečná množina znaků zabraňuje, aby se dvě různé databáze seskupily pod stejný prefix.

19. **Co dělá Python health checker jinak než Bash?**
    Poskytuje versioned JSON, typované výsledky, injektovatelné systémové volání a testovatelné mapování severit na exit kódy.

20. **Co byste doplnil před produkčním použitím?**
    Remote state se zamykáním, secrets management, policy checks, Molecule testy, reálný Proxmox plan v labu, off-site immutable backups, restore drill, alert routing a code review.

## Otestované vs. netestované funkce

| Funkce | Skutečně ověřeno lokálně | Neověřeno |
| --- | --- | --- |
| OpenTofu | `fmt`, `init`, signed lock, `validate`, `console` evaluace | `plan`, `apply`, skutečné Proxmox API, clone a boot |
| Ansible | inventory, syntax, production-profile lint | convergence, package install, service restart, SSH login |
| PostgreSQL backup | syntax, ShellCheck, reálný dump/restore/data v Dockeru, retention | produkční objem dat, cron/scheduler a server permissions |
| Linux health-check | syntax, ShellCheck, reálné read-only spuštění, mocked failures | distribuce bez `free`, `df`, `systemctl` |
| Python | Ruff, 14 unit testů, reálné JSON CLI | dlouhodobý provoz a alerting |
| Kubernetes | YAML parsing a linting | cluster validation, image pull, scheduling, probes |
| systemd | unit syntax s dočasnou cestou, calendar | instalace, sandbox compatibility, timer execution |
| GitHub Actions | `actionlint`, YAML parse | hosted runner execution po push/PR |

## Známé omezení

- Proxmox endpoint, šablona, datastore a bridge nejsou validované proti živému API.
- Konfigurace používá lokální state; produkce by potřebovala remote state a locking.
- Příklad používá DHCP a neobsahuje firewall, DNS ani jemné RBAC.
- Ansible role podporuje Debian-family hosty; cross-distro design je vědomá limitace.
- Backup akceptuje bezpečný prefix `[a-zA-Z0-9_-]+`; exotické názvy databází se musí nejdřív explicitně navrhnout.
- Retention používá lokální `mtime`, není immutable off-site a neřeší objemné archivy na jiném úložišti.
- Skript ověřuje, že restore proběhne a databáze odpovídá; srovnání úplného datového obsahu prováděl externí test.
- Kubernetes image je záměrně na `.invalid` registry a manifest není určen k přímému nasazení.
- systemd jednotky jsou konceptuální a jejich sandbox se může lišit podle verze systemd.
- Hosted CI zatím neběžela, protože větev nebyla publikovaná.

## Jak pomohla AI

- Devin navrhl strukturu projektu, doplnil implementaci, dokumentaci a CI podle zadaných požadavků.
- Pomohl s hledáním aktuální dokumentace providera a interpretací výstupu nástrojů.
- Na základě skutečných failures opravil parsing health-checku, neplatný Ansible modul, systemd directive, YAML lint a Python edge case.
- První pokus o PostgreSQL integraci odhalil chybu v testovacím wrapperu — `docker exec` bez `-i` neposlal SQL heredoc do `psql`. Po opravě na `-i` prošel reálný restore i datová kontrola.
- AI výstup nebyl považován za důkaz správnosti; každá netriviální změna prošla nezávislým nástrojem nebo review.

## Jak byl vygenerovaný kód nezávisle validován

1. **Provider a dokumentace:** schema bylo staženo po `tofu init` a porovnáno s bpg/proxmox v0.125.2 dokumentací.
2. **Syntaxe a lint:** `tofu validate`, `ansible-lint`, `shellcheck`, `ruff`, `yamllint` a `actionlint`.
3. **Unit testy:** 14 pytest testů používá mocky pro disk, paměť, services, JSON a exit kódy.
4. **Reálná izolovaná integrace:** lokální PostgreSQL 16 Docker kontejner provedl dump, `pg_restore`, datový dotaz a retention.
5. **Negativní testy:** mocked archive-validation failure, neplatné disk/memory výstupy a neaktivní service stav.
6. **Bezpečnostní review:** hledání credentials, produkčních domén/IP, destruktivních příkazů a nebezpečných defaultů.
7. **Git hygiene:** `git diff --check`, kontrola práv a absence nechtěných build/tool artefaktů.

## Připravená závěrečná věta

„Nemůžu tvrdit, že jsem nasadil produkční Proxmox infrastrukturu — a taky jsem to zde záměrně nedělal. Mohu ale ukázat validní OpenTofu konfiguraci s lockovaným providerem, guarded Ansible workflow, reálně otestovaný backup/restore proces v izolovaném PostgreSQL kontejneru, monitorovatelné health-checks a reproducible validation. To je přesně ten rozdíl mezi demem a produkčním rolloutem, který by šel do labu teprve přes `plan`, review a schválené credentials.“
