#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_NAME=${0##*/}
BACKUP_DIR=${BACKUP_DIR:-./backups}
RETENTION_DAYS=${RETENTION_DAYS:-14}
VERIFY_RESTORE=0
TEMP_DIR=""
ARCHIVE_NAME=""
VERIFY_DB=""
VERIFY_DB_CREATED=0

log() {
  local level=$1
  shift
  printf '%s [%s] %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$level" "$*" >&2
}

usage() {
  cat <<USAGE
Usage: PGDATABASE=<database> ${SCRIPT_NAME} [--verify-restore] [--backup-dir PATH] [--retention-days DAYS]

Creates a PostgreSQL custom-format dump, validates it, and publishes it atomically.
Connection settings and credentials are read from standard PG* environment variables.

Options:
  --verify-restore       Restore into a unique temporary database before publishing.
  --backup-dir PATH      Backup destination (default: ./backups or BACKUP_DIR).
  --retention-days DAYS  Delete only matching dumps older than DAYS (default: 14).
  -h, --help             Show this help.
USAGE
}

die() {
  log ERROR "$*"
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

cleanup() {
  local status=$?

  if [[ $VERIFY_DB_CREATED -eq 1 && -n $VERIFY_DB ]]; then
    if dropdb -- "$VERIFY_DB"; then
      log INFO "Dropped temporary restore database: $VERIFY_DB"
    else
      log WARN "Could not drop temporary restore database: $VERIFY_DB"
    fi
  fi

  if [[ -n $TEMP_DIR && -d $TEMP_DIR ]]; then
    if [[ -n $ARCHIVE_NAME ]]; then
      rm -f -- "${TEMP_DIR}/${ARCHIVE_NAME}"
    fi
    if ! rmdir -- "$TEMP_DIR" 2>/dev/null; then
      log WARN "Temporary directory was not empty; inspect it manually: $TEMP_DIR"
    fi
  fi

  exit "$status"
}

on_error() {
  local status=$?
  log ERROR "Command failed at line ${BASH_LINENO[0]} with exit code $status"
  exit "$status"
}

verify_restore() {
  local timestamp=$1

  VERIFY_DB="nesax_restore_${timestamp,,}_$$"
  log INFO "Creating isolated restore verification database: $VERIFY_DB"
  createdb -- "$VERIFY_DB"
  VERIFY_DB_CREATED=1

  pg_restore \
    --exit-on-error \
    --no-owner \
    --no-privileges \
    --dbname="$VERIFY_DB" \
    "${TEMP_DIR}/${ARCHIVE_NAME}"

  psql \
    --dbname="$VERIFY_DB" \
    --set=ON_ERROR_STOP=1 \
    --command='SELECT 1;' >/dev/null

  dropdb -- "$VERIFY_DB"
  VERIFY_DB_CREATED=0
  VERIFY_DB=""
  log INFO "Isolated restore verification succeeded"
}

apply_retention() {
  local prefix=$1

  log INFO "Applying ${RETENTION_DAYS}-day retention to prefix: $prefix"
  find "$BACKUP_DIR" \
    -maxdepth 1 \
    -type f \
    -name "${prefix}-*.dump" \
    -mtime "+${RETENTION_DAYS}" \
    -print \
    -delete
}

main() {
  local timestamp
  local prefix
  local final_path

  while (($# > 0)); do
    case $1 in
      --verify-restore)
        VERIFY_RESTORE=1
        shift
        ;;
      --backup-dir)
        (($# >= 2)) || die "--backup-dir requires a path"
        BACKUP_DIR=$2
        shift 2
        ;;
      --retention-days)
        (($# >= 2)) || die "--retention-days requires a number"
        RETENTION_DAYS=$2
        shift 2
        ;;
      -h | --help)
        usage
        return 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  [[ -n ${PGDATABASE:-} ]] || die "PGDATABASE must be set"
  [[ $RETENTION_DAYS =~ ^[0-9]+$ ]] || die "Retention must be a non-negative integer"
  RETENTION_DAYS=$((10#$RETENTION_DAYS))
  ((RETENTION_DAYS >= 1 && RETENTION_DAYS <= 3650)) || die "Retention must be between 1 and 3650 days"

  require_command pg_dump
  require_command pg_restore
  if ((VERIFY_RESTORE == 1)); then
    require_command createdb
    require_command dropdb
    require_command psql
  fi

  mkdir -p -- "$BACKUP_DIR"
  BACKUP_DIR=$(cd -- "$BACKUP_DIR" && pwd -P)
  [[ $BACKUP_DIR != / ]] || die "Refusing to use the filesystem root as backup directory"

  timestamp=$(date -u +'%Y%m%dT%H%M%SZ')
  [[ $PGDATABASE =~ ^[a-zA-Z0-9_-]+$ ]] || die "PGDATABASE must contain only letters, digits, underscores, and hyphens for safe retention"
  prefix=$PGDATABASE
  ARCHIVE_NAME="${prefix}-${timestamp}-$$.dump"
  final_path="${BACKUP_DIR}/${ARCHIVE_NAME}"
  TEMP_DIR=$(mktemp -d "${BACKUP_DIR}/.tmp.${timestamp}.XXXXXXXX")

  log INFO "Creating PostgreSQL dump for database: $PGDATABASE"
  pg_dump \
    --format=custom \
    --compress=6 \
    --file="${TEMP_DIR}/${ARCHIVE_NAME}" \
    -- "$PGDATABASE"

  [[ -s ${TEMP_DIR}/${ARCHIVE_NAME} ]] || die "Dump is empty"
  pg_restore --list "${TEMP_DIR}/${ARCHIVE_NAME}" >/dev/null
  log INFO "Archive table of contents is readable"

  if ((VERIFY_RESTORE == 1)); then
    verify_restore "$timestamp"
  fi

  mv -- "${TEMP_DIR}/${ARCHIVE_NAME}" "$final_path"
  log INFO "Published validated backup: $final_path"

  apply_retention "$prefix"
  log INFO "Backup completed successfully"
}

trap cleanup EXIT
trap on_error ERR
main "$@"
