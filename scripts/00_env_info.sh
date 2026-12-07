#!/usr/bin/env bash
# Record the machine the experiments run on ($RESULTS/env.txt).
set -uo pipefail
source "$(dirname "$0")/../config/common.sh"
mkdir -p "$RESULTS" "$DATA_ROOT"
{
  echo "date: $(now_iso)"
  echo "host: $(hostname)"
  if [ "$OS" = Darwin ]; then
    echo "os: macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), kernel $(uname -r) $(uname -m)"
    echo "model: $(sysctl -n hw.model)"
    echo "cpu: $(sysctl -n machdep.cpu.brand_string)"
    echo "cores: $(sysctl -n hw.physicalcpu) physical / $(sysctl -n hw.logicalcpu) logical;" \
         "performance cores: $(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo n/a)," \
         "efficiency cores: $(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null || echo n/a);" \
         "MAX_THREADS used: $MAX_THREADS"
    echo "memory: $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 )) GiB"
    echo; echo "## data directory: $DATA_ROOT"; df -h "$DATA_ROOT"
    dev=$(df "$DATA_ROOT" | awk 'NR==2{print $1}')
    echo "file system: $(mount | awk -v d="$dev" '$1==d' | head -1)"
    diskutil info "$dev" 2>/dev/null | grep -E "Device / Media Name|Solid State|Protocol|Type \(Bundle\)" || true
    echo; echo "## power"; pmset -g batt 2>/dev/null | head -2
    pmset -g 2>/dev/null | grep -Ei "lowpowermode|powermode" || true
    echo; echo "## memory pressure"; memory_pressure 2>/dev/null | tail -1 || true
    echo; echo "## limits"; echo "open files: $(ulimit -n) (kern.maxfilesperproc $(sysctl -n kern.maxfilesperproc))"
    echo; echo "## compiler"; c++ --version 2>/dev/null | head -1
    echo; echo "## bash"; echo "$BASH_VERSION"
    echo; echo "## cycle counters (/usr/bin/time -l)"
    /usr/bin/time -l true 2>&1 | grep -E "instructions retired|cycles elapsed" || echo "not reported"
  else
    [ -r /etc/os-release ] && . /etc/os-release && echo "os: ${PRETTY_NAME:-unknown}"
    echo "kernel: $(uname -srvm)"
    echo "physical cores: $(physical_cores)   logical CPUs: $(logical_cpus)   MAX_THREADS used: $MAX_THREADS"
    echo; echo "## lscpu"; lscpu 2>/dev/null | grep -vi '^flags'
    echo; echo "## memory"; free -h
    echo; echo "## data directory: $DATA_ROOT"; df -hT "$DATA_ROOT"
    dev=$(df --output=source "$DATA_ROOT" | tail -1)
    echo; echo "## block devices"; lsblk -o NAME,MODEL,SIZE,ROTA,TYPE,MOUNTPOINT 2>/dev/null || true
    echo "device of data dir: $dev"
    echo; echo "## CPU frequency governor"
    cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "n/a"
    echo; echo "## transparent hugepages"
    cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || echo "n/a"
    echo; echo "## limits"; echo "open files: $(ulimit -n)"
    echo; echo "## compiler"; g++ --version 2>/dev/null | head -1
    echo; echo "## perf"; command -v perf >/dev/null && perf --version || echo "perf not installed"
  fi
} > "$RESULTS/env.txt" 2>&1
cat "$RESULTS/env.txt"
