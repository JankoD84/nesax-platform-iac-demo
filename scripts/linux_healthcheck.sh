#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_NAME=${0##*/}
export LC_ALL=C
DISK_WARNING=80
DISK_CRITICAL=90
MEMORY_WARNING=80
MEMORY_CRITICAL=90
OVERALL_STATUS=0
SERVICES=()

usage() {
  cat <<USAGE
Usage: ${SCRIPT_NAME} [--service NAME]...

Read-only Linux health summary for disk, memory, uptime, and optional services.
Exit codes: 0=ok, 1=warning, 2=critical, 3=usage error.
USAGE
}

record_status() {
  local status=$1
  if ((status > OVERALL_STATUS)); then
    OVERALL_STATUS=$status
  fi
}

evaluate_percentage() {
  local label=$1
  local value=$2
  local warning=$3
  local critical=$4

  if ((value >= critical)); then
    printf 'CRITICAL: %s usage is %s%%\n' "$label" "$value"
    record_status 2
  elif ((value >= warning)); then
    printf 'WARNING: %s usage is %s%%\n' "$label" "$value"
    record_status 1
  else
    printf 'OK: %s usage is %s%%\n' "$label" "$value"
  fi
}

print_command_value() {
  local label=$1
  local output
  shift

  if output=$("$@" 2>/dev/null); then
    printf '%s: %s\n' "$label" "$output"
  else
    printf 'CRITICAL: unable to read %s\n' "$label"
    record_status 2
  fi
}

check_disks() {
  local filesystem blocks used available capacity mount_point
  local df_output

  printf '\n== Filesystems ==\n'
  if ! df_output=$(df -P -x tmpfs -x devtmpfs -x squashfs -x efivarfs); then
    printf 'CRITICAL: unable to read filesystem usage\n'
    record_status 2
    return 0
  fi

  while IFS=' ' read -r filesystem blocks used available capacity mount_point; do
    [[ $filesystem == Filesystem ]] && continue
    printf '%-24s used=%sKiB available=%sKiB total=%sKiB mount=%s\n' \
      "$filesystem" "$used" "$available" "$blocks" "$mount_point"
    if [[ $capacity =~ ^[0-9]+%$ ]]; then
      evaluate_percentage "disk ${mount_point}" "${capacity%\%}" "$DISK_WARNING" "$DISK_CRITICAL"
    else
      printf 'WARNING: could not parse usage for disk %s\n' "$mount_point"
      record_status 1
    fi
  done <<< "$df_output"
}

check_memory() {
  local total available used_percent
  local free_output

  printf '\n== Memory ==\n'
  if ! free_output=$(free -m); then
    printf 'CRITICAL: unable to read memory usage\n'
    record_status 2
    return 0
  fi

  IFS=' ' read -r total available < <(awk '/^Mem:/ {print $2, $7}' <<< "$free_output")
  if [[ ! $total =~ ^[0-9]+$ || ! $available =~ ^[0-9]+$ ]]; then
    printf 'CRITICAL: unable to parse memory usage\n'
    record_status 2
    return 0
  fi
  if ((total == 0 || available > total)); then
    printf 'CRITICAL: inconsistent memory counters\n'
    record_status 2
    return 0
  fi

  used_percent=$(((total - available) * 100 / total))
  printf 'Total: %s MiB; available: %s MiB\n' "$total" "$available"
  evaluate_percentage "memory" "$used_percent" "$MEMORY_WARNING" "$MEMORY_CRITICAL"
}

check_services() {
  local service
  local service_status

  ((${#SERVICES[@]} > 0)) || return 0
  printf '\n== Services ==\n'
  if ! command -v systemctl >/dev/null 2>&1; then
    printf 'WARNING: systemctl is unavailable; service checks were skipped\n'
    record_status 1
    return 0
  fi

  for service in "${SERVICES[@]}"; do
    if service_status=$(systemctl is-active "$service" 2>&1); then
      printf 'OK: %s is %s\n' "$service" "$service_status"
    else
      printf 'CRITICAL: %s is %s\n' "$service" "$service_status"
      record_status 2
    fi
  done
}

main() {
  while (($# > 0)); do
    case $1 in
      --service)
        (($# >= 2)) || {
          usage >&2
          exit 3
        }
        SERVICES+=("$2")
        shift 2
        ;;
      -h | --help)
        usage
        return 0
        ;;
      *)
        printf 'Unknown option: %s\n' "$1" >&2
        usage >&2
        exit 3
        ;;
    esac
  done

  printf '== System ==\n'
  print_command_value Host hostname
  print_command_value Kernel uname -srmo
  print_command_value Uptime uptime
  print_command_value 'Load average' cat /proc/loadavg

  check_disks
  check_memory
  check_services

  printf '\nOverall status: %s\n' "$OVERALL_STATUS"
  return "$OVERALL_STATUS"
}

main "$@"
